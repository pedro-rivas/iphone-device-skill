// Stream the iPhone's system log over USB (com.apple.syslog_relay).
// Uses appium-ios-device, which ships with the Appium XCUITest driver.
//
//   node syslog.mjs UDID [regex]                 raw lines (optionally only those matching regex)
//   node syslog.mjs UDID --notifications [apps]  one line per notification delivered on the phone:
//        09:41:07  WhatsApp (net.whatsapp.WhatsApp)  id=3F2A-91BC  -> LockScreen, NotificationCenter, Alert
//     `apps` is an optional JSON file {bundleId: name} used to print app names.
//
// iOS redacts notification text in the log (<private>), so this tells you WHICH app
// notified and WHEN; read the text from the banner or Notification Center.
import { createRequire } from 'node:module';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const [udid, mode, extra] = process.argv.slice(2);
if (!udid) { console.error('usage: node syslog.mjs UDID [regex | --notifications [apps.json]]'); process.exit(2); }

const base = path.join(os.homedir(), '.appium/node_modules/appium-xcuitest-driver/node_modules/');
const require = createRequire(base);
const { services } = require('appium-ios-device');

const notifMode = mode === '--notifications';
const re = !notifMode && mode ? new RegExp(mode, 'i') : null;
let names = {};
if (notifMode && extra) { try { names = JSON.parse(fs.readFileSync(extra, 'utf8')); } catch {} }

// SpringBoard logs every request it accepts, from any app, local or push:
//   SpringBoard(UserNotificationsServer)[37] <Notice>: [com.whatsapp] Adding notification request 3F2A-91BC to destinations: (\n  BulletinDestinationLockScreen, ...\n), contentDate: ...
const NOTIF = /^(\w{3}\s+\d+\s+(\d\d:\d\d:\d\d)).*SpringBoard\(UserNotificationsServer\).*?\[([^\]]+)\] Adding notification request (\S+) to destinations: \(([^)]*)\)/s;
const PUSH = /^(\w{3}\s+\d+\s+(\d\d:\d\d:\d\d))\s+\S+\s+apsd(?:\([^)]*\))?\[\d+\]\s+<\w+>:\s+(.*(?:Received|Incoming|delivering).*(?:topic|message|push|notification).*)$/is;
const seen = new Set();
let buf = '';

function handle(entry) {
  if (!notifMode) {
    if (!re || re.test(entry)) process.stdout.write(entry.endsWith('\n') ? entry : entry + '\n');
    return;
  }
  // apsd logs the raw push arriving from Apple's servers, before (and even if not)
  // a notification is shown — e.g. pushes that are silent or that the app suppresses.
  // Off by default: apsd also logs routine connection housekeeping in the same words,
  // so this is noisy. Enable with IPHONE_PUSHES=1 when debugging "did a push arrive at all?".
  const p = process.env.IPHONE_PUSHES === '1' ? PUSH.exec(entry) : null;
  if (p) {
    const key = p[2] + entry.slice(0, 200);
    if (!seen.has(key)) { seen.add(key); process.stdout.write(`${p[2]}  push received by apsd: ${p[3].trim().slice(0, 160)}\n`); }
    return;
  }
  const m = NOTIF.exec(entry);
  if (!m) return;
  const [, , time, bundle, id, destRaw] = m;
  if (seen.has(id)) return;              // the same request can be logged more than once
  seen.add(id);
  if (seen.size > 500) seen.clear();
  const dests = destRaw.split(/[,\n]/).map((s) => s.trim().replace(/^BulletinDestination/, '')).filter(Boolean);
  const name = names[bundle] ? `${names[bundle]} (${bundle})` : bundle;
  process.stdout.write(`${time}  ${name}  id=${id}  -> ${dests.join(', ') || '?'}\n`);
}

const svc = await services.startSyslogService(udid);
svc.start((chunk) => {
  // Log entries can span several lines (e.g. the destinations list); a new entry
  // starts with "Mon DD HH:MM:SS". Join continuation lines before matching.
  for (const line of String(chunk).split('\n')) {
    if (/^\w{3}\s+\d+\s+\d\d:\d\d:\d\d /.test(line)) { if (buf) handle(buf); buf = line; }
    else if (line) buf += '\n' + line;
  }
});
if (notifMode) console.log('listening for notifications... (Ctrl+C to stop)');
const stop = () => { if (buf) handle(buf); try { svc.close(); } catch {} process.exit(0); };
process.on('SIGINT', stop);
process.on('SIGTERM', stop);
