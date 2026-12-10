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
  // photos come as the photo engine would give them: 800x600 letterboxed (~40 KB)
  return ph ? "screen/" + encodeURI(ph) : null;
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
  sys_getPrivateDiskSymbol: () => "C:\\",   // the UI appends "slitemplate\\No.swf" directly
  sys_getActiveWorkPath: () => "C:\\",
  sys_getDiskSpace: () => 1923072, sys_getDiskSpaceLeft: () => 1500000,
  sys_getstringdispwidth: (s, size) => Math.round(String(s ?? "").length * (Number(size) || 20) * 0.55),
  sys_getchardispwidth: (c, size) => Math.round((Number(size) || 20) * 0.55),
  locale_loadString: (id) => {
    // the main menu draws "Settings" last: then replay the keys a view asked for
    if (id === "IDS_Settings" && S.menuKeys) {
      const ks = S.menuKeys; S.menuKeys = null;
      ks.forEach((k, i) => setTimeout(() => sendKey(k), 1500 + i * 600));
    }
    return String(id ?? "").replace(/^IDS_/, "");
  },
  locale_getstringByteLen: (s) => String(s ?? "").length,
  locale_loadLanguage: () => 1,
  // --- photo engine: decodes a JPEG and draws it under the Flash layer.
  // Decoded status as the UI tests it: -2 not yet, 0 ok, -1 error.
  pe_Open: (p) => { S.pePath = p; S.peErr = -2; preload(p); return 0; },
  pe_Show: () => { showPhoto(S.pePath); return 0; },
  // pe_Rotate(path, angle) is how PLAY.SWF starts decoding a photo: the engine
  // then draws it by itself; the UI polls GetDecodedErr(path) until it is 0
  pe_Rotate: (p, ang) => { S.pePath = p; S.peRot = Number(ang) || 0; preload(p); showPhoto(p); return 0; },
  pe_GetDecodedErr: (p) => (p === undefined ? S.peErr : pathStatus(p)),
  pe_GetStatus: () => S.peErr,
  pe_GetState: () => 1,
  pe_StopDecode: () => 0, pe_Close: () => 0,
  pe_GetPlayRatio: () => 0, pe_SetPlayRatio: () => 0,
  pe_GetSlideShowTime: () => S.slideTime, pe_SetSlideShowTime: (v) => { S.slideTime = Number(v); return 0; },
  pe_GetSlideShowEffect: () => 0, pe_GetRotation: () => 0, pe_GetOrientate: () => 0,
  pe_GetClockEnable: () => 1, pe_GetMusicEnable: () => 0,
  fs_checkFileExist: (p) => (assetUrl(p) ? 1 : 0),
  // --- media library: the photo disk's catalogue, here the owner's photos
  sys_media2Disk: () => "D",                 // drive letter; the UI appends ":\\"
  sys_checkCardStatus: () => 0, sys_checkUsbStatus: () => 0, sys_checkCFStatus: () => 0,
  ml_openDB: () => 0, ml_closeDB: () => 0, ml_disableDB: () => 0, ml_updateDB: () => 0,
  ml_getDBCreateStatus: () => 1,
  ml_openView: () => 0,
  ml_getNum: () => photos.length,
  ml_GetAlbumNum: () => 0,
  ml_getInfo: (a, b) => mlInfo(a, b),
};
S.peErr = -2; S.slideTime = 0;   // index into PLAY.SWF interval_time: 0=5 s, 1=10 s, 2=30 s, 3=1 min, 4=5 min, 5=30 min ...
// ML_CMD_*: 0 size, 1 date, 2 time, 3 path, 4 long name, 5 width, 6 height, 7 pic date, 8 pic time, 9 tag
const dims = new Map();
function mlInfo(a, b) {
  const cmd = Number(a), idx = Number(b);          // ml_getInfo(cmd, index), seen in the call log
  const p = photos[idx]; if (!p) return "";
  const d = dims.get(p) || [800, 600];
  switch (cmd) {
    case 3: return "D:\\" + p.replace(/\//g, "\\");
    case 4: return p.split("/").pop();
    case 5: return d[0];
    case 6: return d[1];
    case 1: case 7: return "2026/12/10";
    case 2: case 8: return "12:00:00";
    case 0: return 1000000;
    default: return 0;
  }
}
const cache = new Map();
// GetDecodedErr(path) is polled until it stops answering -2 (not decoded yet)
function pathStatus(p) {
  const u = assetUrl(p); if (!u) return -1;
  let img = cache.get(u);
  if (!img) { preload(p); img = cache.get(u); }
  return img.complete ? (img.naturalWidth ? 0 : -1) : -2;
}
function preload(p) {
  const u = assetUrl(p); if (!u) { S.peErr = -1; return; }
  let img = cache.get(u);
  if (!img) { img = new Image(); img.src = u; cache.set(u, img); }
  const done = () => { S.peErr = 0; void dims; };
  if (img.complete && img.naturalWidth) done();
  else { img.onload = done; img.onerror = () => { S.peErr = -1; }; }
}
function showPhoto(p) {
  const u = assetUrl(p); if (!u) return;
  const b = $("bg");
  if (!u.startsWith("screen/")) { b.style.objectFit = "cover"; setBg(u); return; }
  // fade out, swap only once the new photo has arrived, fade in
  const want = ++S.showSeq;
  let img = cache.get(u);
  if (!img) { preload(p); img = cache.get(u); }
  b.style.objectFit = "contain"; b.style.opacity = 0;
  const swap = () => {
    if (want !== S.showSeq) return;              // a newer photo was asked meanwhile
    setTimeout(() => { if (want === S.showSeq) { setBg(u); b.style.opacity = 1; } }, 400);
  };
  if (img.complete) swap(); else img.addEventListener("load", swap, { once: true });
}
S.showSeq = 0;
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
  const onTrace = (msg) => log("", String(msg), null, true, "trace");
  box.appendChild(player);
  player.traceObserver = onTrace;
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
    // the UI loads pictures as clips by drive path (MovieClipLoader.loadClip
    // "D:\\dir\\file.jpeg"); http URLs treat "\\" as "/", so map the drive
    urlRewriteRules: [
      [/^[d-z]:[\\/]*/i, location.origin + "/screen/"],
      [/^c:[\\/]*/i, location.origin + "/assets/"],
    ],
    publicPath: "ruffle/",
  }).then(() => { player.traceObserver = onTrace; })   // the instance exists only now
    .catch((e) => log("ruffle.load", [String(e)], null, false));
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
  if (photos.length) $("nphotos").textContent = `${photos.length} foto vere dal backup`;
  else {
    // no key cookie yet: ask for it here instead of in the address bar
    $("nphotos").innerHTML = 'Foto private: chiave d\'accesso <input id="pkey" size="12" autocomplete="off"> <button id="pkeyok">Usa</button>';
    const go = () => { const k = $("pkey").value.trim(); if (k) location.href = "/?k=" + encodeURIComponent(k); };
    $("pkeyok").onclick = go;
    $("pkey").onkeydown = (e) => { if (e.key === "Enter") go(); };
  }
  document.querySelectorAll("#views button").forEach((b) => b.onclick = () => {
    let v = b.dataset.swf === "CLOCK" ? `CLOCK${S.clockIndex}.SWF` : b.dataset.swf;
    // the slideshow and the browser need MAIN.SWF as parent (MainSWF.*):
    // open the main menu and press the joystick as the owner would
    const via = { "PLAY.SWF": ["Enter"], "BROWSE.SWF": ["ArrowLeft", "Enter"] }[v];
    if (via) { S.menuKeys = via; v = "MAIN.SWF"; }
    $("swf").value = v; $("bgsel").value = ""; load();
    document.querySelectorAll("#views button").forEach((x) => x.classList.toggle("on", x === b));
  });
  const swfs = assets.filter((p) => /\.swf$/i.test(p) && !p.includes("/"))
    .sort((a, b) => a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" }));
  $("swf").add(new Option("sveglia classic (nostra)", "../custom/sveglia-classic.swf"));
  $("swf").add(new Option("sveglia smooth (nostra)", "../custom/sveglia-smooth.swf"));
  for (const s of swfs) $("swf").add(new Option(s, s));
  for (const j of assets.filter((p) => /\.jpe?g$/i.test(p))) $("bgsel").add(new Option(j, j));
  const saved = (localStorage.getItem("spf4628.swf") || "CLOCK0.SWF").replace("../custom/sveglia.swf", "../custom/sveglia-classic.swf");
  $("swf").value = saved; if (!$("swf").value) $("swf").value = "CLOCK0.SWF";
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

// --- the frame's controls: a 4-way joystick with a centre click, and a key on top.
// Arrows and Enter are the standard Flash key codes the UI tests (37-40, 13).
// The top key is mapped to Escape (27), which MAIN.SWF handles as its home/back
// hotkey; to be checked against the real frame.
const KEYS = {
  ArrowUp: ["ArrowUp", "ArrowUp"], ArrowDown: ["ArrowDown", "ArrowDown"],
  ArrowLeft: ["ArrowLeft", "ArrowLeft"], ArrowRight: ["ArrowRight", "ArrowRight"],
  Enter: ["Enter", "Enter"], power: ["Escape", "Escape"],
};
function sendKey(k) {
  const [key, code] = KEYS[k] || []; if (!player || !key) return;
  player.focus();
  for (const type of ["keydown", "keyup"]) {
    const ev = new KeyboardEvent(type, { key, code, bubbles: true, cancelable: true });
    player.dispatchEvent(ev);
  }
  const b = document.querySelector(`#pad [data-k="${k}"]`);
  if (b) { b.classList.add("hit"); setTimeout(() => b.classList.remove("hit"), 150); }
}
document.querySelectorAll("#pad [data-k]").forEach((b) => b.addEventListener("click", () => sendKey(b.dataset.k)));
window.addEventListener("keydown", (e) => {
  if (!e.isTrusted) return;            // our own synthetic events
  if (/^(INPUT|SELECT|TEXTAREA)$/.test(document.activeElement?.tagName || "")) return;
  const k = e.key === " " ? "power" : KEYS[e.key] ? e.key : null;
  if (!k) return;
  e.preventDefault(); e.stopPropagation();
  sendKey(k);
}, true);
