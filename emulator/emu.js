// Simulated SPF4628 firmware for the frame's Flash UI running in Ruffle.
// The SWFs reach the firmware through ExternalInterface.call("sys_getHour"),
// which Ruffle evaluates as a global JavaScript function: every native name
// found in the SWFs (natives.json) is defined here; unknown ones are logged.
"use strict";
const $ = (id) => document.getElementById(id);
const S = {
  offset: 0,            // ms added to the PC clock
  mode24: true,
  clockIndex: 0,
  alarm: { h: 7, m: 0, on: false, ring: 0 },
  volume: 5, lang: 0,
  pePath: null,
};
let assets = [];        // relative paths of the frame's UI files (assets-index.json)
const lower = new Map();
let photos = [];        // the owner's photos (photos-index.json, needs the access key)
const plower = new Map();

// --- path mapping: "C:\\clock\\00.jpg" -> "assets/CLOCK/00.JPG"
// C: is the hidden UI disk; any other drive is the photo disk (or a card)
function assetUrl(p) {
  if (!p) return null;
  const s = String(p), drive = (/^([a-zA-Z]):/.exec(s) || [])[1];
  const rel = s.replace(/^[a-zA-Z]:/, "").replace(/\\/g, "/").replace(/^\/+/, "").toLowerCase();
  if (!drive || drive.toUpperCase() === "C") { const hit = lower.get(rel); if (hit) return "assets/" + hit; }
  const ph = plower.get(rel) || [...plower.entries()].find(([k]) => k.endsWith("/" + rel.split("/").pop()))?.[1];
  return ph ? "photos/" + encodeURI(ph) : null;
}

// --- time
const now = () => new Date(Date.now() + S.offset);
const impl = {
  sys_getYear: () => now().getFullYear(),
  sys_getMonth: () => now().getMonth() + 1,
  sys_getDay: () => now().getDate(),
  sys_getWeek: () => now().getDay(),
  sys_getHour: () => now().getHours(),
  sys_getMin: () => now().getMinutes(),
  sys_getSecond: () => now().getSeconds(),
  sys_getClockMode: () => (S.mode24 ? 1 : 0),
  sys_getHour24To12: () => (S.mode24 ? 0 : 1),
  sys_setHour24To12: (v) => { S.mode24 = !Number(v); syncUi(); },
  sys_getNianYueRi: () => 0,
  sys_getRtcTimeFlag: () => 1,
  sys_getEXTRTC_EN: () => 1,
  sys_getClockIndex: () => S.clockIndex,
  sys_setClockIndex: (v) => { S.clockIndex = Number(v) || 0; },
  sys_getAlarmHour: () => S.alarm.h,
  sys_getAlarmMin: () => S.alarm.m,
  sys_getAlarmEnable: () => (S.alarm.on ? 1 : 0),
  sys_getAlarmRing: () => S.alarm.ring,
  sys_setAlarmHour: (v) => { S.alarm.h = Number(v); syncUi(); },
  sys_setAlarmMin: (v) => { S.alarm.m = Number(v); syncUi(); },
  sys_setAlarmEnable: (v) => { S.alarm.on = !!Number(v); syncUi(); },
  sys_setAlarmRing: (v) => { S.alarm.ring = Number(v); },
  sys_getVolume: () => S.volume,
  sys_setVolume: (v) => { S.volume = Number(v); },
  sys_getFwVersion: () => "1777.0000",
  sys_getCurLanguage: () => S.lang,
  sys_getDefaultLang: () => 0,
  sys_getBackLightStrength: () => 5,
  sys_getBrightnessNum: () => 5,
  sys_getOrientate: () => 0,
  sys_getPrivateDiskSymbol: () => "C",
  sys_getActiveWorkPath: () => "C:\\",
  sys_getDiskSpace: () => 1923072, sys_getDiskSpaceLeft: () => 1500000,
  sys_getstringdispwidth: (s, size) => Math.round(String(s ?? "").length * (Number(size) || 20) * 0.55),
  sys_getchardispwidth: (c, size) => Math.round((Number(size) || 20) * 0.55),
  locale_loadString: (id) => String(id ?? "").replace(/^IDS_/, ""),
  locale_getstringByteLen: (s) => String(s ?? "").length,
  locale_loadLanguage: () => 1,
  pe_Open: (p) => { S.pePath = p; return 1; },
  pe_Show: () => { const u = assetUrl(S.pePath); if (u) setBg(u); return 1; },
  pe_Close: () => 1,
  pe_GetClockEnable: () => 1,
  fs_checkFileExist: (p) => (assetUrl(p) ? 1 : 0),
};
const quietRe = /^sys_get(Year|Month|Day|Week|Hour|Min|Second|ClockMode|Hour24To12|NianYueRi)$/;

// --- call log
let ncalls = 0;
function log(name, args, ret, known, kind) {
  ncalls++; $("ncalls").textContent = ncalls;
  if ($("quiet").checked && quietRe.test(name)) return;
  const el = document.createElement("div");
  if (kind === "trace") { el.className = "t"; el.textContent = "trace: " + args; }
  else {
    if (!known) el.className = "u";
    el.textContent = `${name}(${args.map((a) => JSON.stringify(a)).join(", ")}) → ${JSON.stringify(ret)}`;
  }
  const L = $("log"); L.appendChild(el);
  while (L.childNodes.length > 400) L.removeChild(L.firstChild);
  L.scrollTop = L.scrollHeight;
}
function define(name) {
  window[name] = (...args) => {
    const f = impl[name];
    let ret = f ? f(...args) : /(^|_)get|^.._Get/.test(name) ? 0 : 1;
    if (ret === undefined) ret = 1;
    log(name, args, ret, !!f);
    return ret;
  };
}

// --- background (the photo engine draws under the Flash layer)
function setBg(url) { const b = $("bg"); if (url) { b.src = url; b.style.display = ""; } else b.style.display = "none"; }
function autoBg(swf) {
  const m = /^clock(\d+)\.swf$/i.exec(swf);
  if (!m) return null;
  return assetUrl(`clock/${String(m[1]).padStart(2, "0")}.jpg`);
}

// --- Ruffle
let player = null;
function load() {
  const swf = $("swf").value;
  const m = /^clock(\d+)\.swf$/i.exec(swf);
  if (m) S.clockIndex = Number(m[1]);
  setBg($("bgsel").value ? "assets/" + $("bgsel").value : autoBg(swf));
  const box = $("player"); box.innerHTML = "";
  const ruffle = window.RufflePlayer.newest();
  player = ruffle.createPlayer();
  player.traceObserver = (msg) => log("", String(msg), null, true, "trace");
  box.appendChild(player);
  player.load({
    url: "shim.swf",                   // defines _global.ExternalInterface, then loads swf
    parameters: { swf },
    base: "assets/",
    allowScriptAccess: true,
    wmode: "transparent",
    backgroundColor: null,
    autoplay: "on",
    unmuteOverlay: "hidden",
    splashScreen: false,
    letterbox: "off",
    contextMenu: "off",
    logLevel: "warn",
    publicPath: "ruffle/",
  }).catch((e) => log("ruffle.load", [String(e)], null, false));
  localStorage.setItem("spf4628.swf", swf);
}

// --- fit the 800x600 screen onto the photo's screen (perspective homography)
// corners of the visible panel in front.jpg (1600x1548), measured by eye
const CORNERS = [[208, 174], [1392, 174], [1411, 1052], [190, 1052]];
function homography(src, dst) {
  const A = [], b = [];
  for (let i = 0; i < 4; i++) {
    const [x, y] = src[i], [u, v] = dst[i];
    A.push([x, y, 1, 0, 0, 0, -u * x, -u * y]); b.push(u);
    A.push([0, 0, 0, x, y, 1, -v * x, -v * y]); b.push(v);
  }
  for (let c = 0; c < 8; c++) {           // Gauss-Jordan
    let p = c; for (let r = c + 1; r < 8; r++) if (Math.abs(A[r][c]) > Math.abs(A[p][c])) p = r;
    [A[c], A[p]] = [A[p], A[c]]; [b[c], b[p]] = [b[p], b[c]];
    for (let r = 0; r < 8; r++) if (r !== c) {
      const f = A[r][c] / A[c][c];
      for (let k = c; k < 8; k++) A[r][k] -= f * A[c][k];
      b[r] -= f * b[c];
    }
  }
  const h = b.map((v, i) => v / A[i][i]);
  return [h[0], h[3], 0, h[6], h[1], h[4], 0, h[7], 0, 0, 1, 0, h[2], h[5], 0, 1];
}
function fit() {
  const img = $("photo"); if (!img.naturalWidth) return;
  const k = img.clientWidth / img.naturalWidth;
  const dst = CORNERS.map(([x, y]) => [x * k, y * k]);
  const m = homography([[0, 0], [800, 0], [800, 600], [0, 600]], dst);
  $("screen").style.transform = `matrix3d(${m.join(",")})`;
}

// --- controls
function syncUi() {
  $("fmt").value = S.mode24 ? "24" : "12";
  $("alarm").value = `${String(S.alarm.h).padStart(2, "0")}:${String(S.alarm.m).padStart(2, "0")}`;
  $("alarmOn").checked = S.alarm.on;
}
function tickTime() {
  if (document.activeElement !== $("time")) $("time").value = now().toTimeString().slice(0, 8);
}

async function main() {
  const names = await (await fetch("natives.json")).json();
  names.forEach(define);
  Object.keys(impl).forEach((n) => { if (!window[n]) define(n); });
  assets = await (await fetch("assets-index.json")).json();
  assets.forEach((p) => lower.set(p.toLowerCase(), p));
  try {
    const r = await fetch("photos-index.json");
    if (r.ok) { photos = await r.json(); photos.forEach((p) => plower.set(p.toLowerCase(), p)); }
  } catch (e) { /* no key: no photos */ }
  $("nphotos").textContent = photos.length ? `${photos.length} foto vere dal backup` : "foto non disponibili (serve la chiave d'accesso)";
  document.querySelectorAll("#views button").forEach((b) => b.onclick = () => {
    const v = b.dataset.swf === "CLOCK" ? `CLOCK${S.clockIndex}.SWF` : b.dataset.swf;
    $("swf").value = v; $("bgsel").value = ""; load();
    document.querySelectorAll("#views button").forEach((x) => x.classList.toggle("on", x === b));
  });
  const swfs = assets.filter((p) => /\.swf$/i.test(p) && !p.includes("/"))
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" }));
  for (const s of swfs) $("swf").add(new Option(s, s));
  for (const j of assets.filter((p) => /\.jpe?g$/i.test(p))) $("bgsel").add(new Option(j, j));
  $("swf").value = localStorage.getItem("spf4628.swf") || "CLOCK0.SWF";
  syncUi();
  window.RufflePlayer = window.RufflePlayer || {};
  window.RufflePlayer.config = { publicPath: "ruffle/", allowScriptAccess: true, polyfills: false };
  $("swf").onchange = load; $("bgsel").onchange = load; $("reload").onclick = load;
  $("focus").onclick = () => player && player.focus();
  $("clear").onclick = () => { $("log").innerHTML = ""; };
  $("now").onclick = () => { S.offset = 0; tickTime(); };
  $("time").onchange = () => {
    const [h, m, s] = $("time").value.split(":").map(Number);
    const d = new Date(); const t = new Date(d); t.setHours(h, m, s || 0, 0);
    S.offset = t - d;
  };
  $("fmt").onchange = () => { S.mode24 = $("fmt").value === "24"; };
  $("alarm").onchange = () => { const [h, m] = $("alarm").value.split(":").map(Number); S.alarm.h = h; S.alarm.m = m; };
  $("alarmOn").onchange = () => { S.alarm.on = $("alarmOn").checked; };
  setInterval(tickTime, 500);
  new ResizeObserver(fit).observe($("photo"));
  $("photo").complete ? fit() : $("photo").addEventListener("load", fit);
  load();
}
main();
