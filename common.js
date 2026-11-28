// دوال مشتركة بين كل الصفحات
const $ = s => document.querySelector(s);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => '&#' + c.charCodeAt(0) + ';');
const ls = k => { try { return localStorage.getItem(k) || '' } catch (e) { return '' } };
const sv = (k, v) => { try { localStorage.setItem(k, v) } catch (e) {} };
// تحويل الأرقام العربية (٠١٢) إلى إنجليزية؛ هذا كان سبب خطأ "invalid format"
const dg = s => String(s ?? '').replace(/[٠-٩]/g, d => '٠١٢٣٤٥٦٧٨٩'.indexOf(d)).replace(/[۰-۹]/g, d => '۰۱۲۳۴۵۶۷۸۹'.indexOf(d));
const phone = s => dg(s).replace(/\D/g, '');
const em = p => phone(p) + '@taxi.app';
const okPhone = p => /^\d{9,13}$/.test(phone(p));
const wa = p => { p = phone(p); return p.startsWith('0') ? '218' + p.slice(1) : p };
const GL = g => g === 'female' ? 'سائقة' : 'سائق';
const stars = (s, c) => c ? '★ ' + (s / c).toFixed(1) + ' (' + c + ')' : 'جديد';
const msg = e => {
  const m = (e && e.message) || String(e);
  if (/already registered/i.test(m)) return 'هذا الرقم مسجّل من قبل، استخدم تسجيل الدخول';
  if (/invalid login/i.test(m)) return 'الرقم أو كلمة السر غير صحيحة';
  if (/list_drivers/i.test(m)) return 'قاعدة البيانات تحتاج تحديثاً: شغّل ملف setup7.sql في Supabase';
  if (/column|schema cache|does not exist/i.test(m)) return 'قاعدة البيانات تحتاج تحديثاً: شغّل ملف setup3.sql في Supabase';
  if (/rate limit/i.test(m)) return 'محاولات كثيرة، انتظر قليلاً ثم أعد المحاولة';
  return m;
};
// وقت العمل: ساعات من 0 إلى 24
const hr = h => h == 0 || h == 24 ? '12 منتصف الليل' : h < 12 ? h + ' ص' : h == 12 ? '12 ظهراً' : (h - 12) + ' م';
const inWin = d => { const t = new Date(), h = t.getHours() + t.getMinutes() / 60, f = d.work_from ?? 8, o = d.work_to ?? 22; return f < o ? h >= f && h < o : h >= f || h < o; };
const tl = d => { const f = d.work_from ?? 8, o = d.work_to ?? 22, t = new Date(), now = (t.getHours() + t.getMinutes() / 60) / 24 * 100, seg = (a, b) => `<i style="left:${a / 24 * 100}%;width:${(b - a) / 24 * 100}%"></i>`;
  return `<div class="tl" dir="ltr" title="شريط اليوم من 12 ص إلى 12 م">${f < o ? seg(f, o) : seg(f, 24) + seg(0, o)}<b style="left:${now}%"></b></div>`; };
if (typeof SB_URL === 'undefined' || SB_URL.includes('PROJECT_ID')) alert('ملف config.js ناقص أو غير معدّل');
const SB = (typeof supabase !== 'undefined') ? supabase.createClient(SB_URL, SB_KEY) : null;

// عرض أي خطأ برمجي على الشاشة بدل صفحة فاضية (للتشخيص)
addEventListener('error', e => { const d = document.createElement('div'); d.style.cssText = 'position:fixed;z-index:99999;bottom:10px;left:10px;right:10px;background:#d8432f;color:#fff;padding:12px;border-radius:12px;font:14px sans-serif;direction:ltr;word-break:break-all'; d.textContent = 'Error: ' + (e.message || e.error) + ' (' + (e.filename || '').split('/').pop() + ':' + e.lineno + ')'; document.body && document.body.appendChild(d); });

// ===== الإشعارات (Web Push) =====
const b64 = s => { const p = '='.repeat((4 - s.length % 4) % 4), r = atob((s + p).replace(/-/g, '+').replace(/_/g, '/')); return Uint8Array.from([...r].map(c => c.charCodeAt(0))); };
async function pushOn(role, ph) {
  try {
    if (!('serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window)) return 'unsupported';
    if (typeof VAPID_PUBLIC === 'undefined' || !VAPID_PUBLIC) return 'noconfig';
    const perm = await Notification.requestPermission(); if (perm !== 'granted') return 'denied';
    const reg = await navigator.serviceWorker.ready;
    const sub = (await reg.pushManager.getSubscription()) || await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: b64(VAPID_PUBLIC) });
    const j = sub.toJSON();
    const { error } = await SB.rpc('save_push', { r: role, ep: j.endpoint, k: j.keys.p256dh, a: j.keys.auth, ph: ph || null });
    return error ? 'تعذر الحفظ: ' + msg(error) : 'ok';
  } catch (e) { return 'خطأ: ' + (e.message || e); }
}
const pushMsg = c => ({ ok: '✅ تم تفعيل الإشعارات', unsupported: 'هذا المتصفح لا يدعم الإشعارات (في الآيفون ثبّت التطبيق على الشاشة الرئيسية أولاً)', noconfig: 'الإشعارات غير مهيأة بعد', denied: 'تم رفض الإذن، فعّله من إعدادات المتصفح للموقع' })[c] || c;

// ===== تثبيت التطبيق =====
let dip = null;
addEventListener('beforeinstallprompt', e => { e.preventDefault(); dip = e; document.querySelectorAll('.inst.hid').forEach(b => b.style.display = ''); });
async function install() {
  if (dip) { dip.prompt(); await dip.userChoice; dip = null; document.querySelectorAll('.inst.hid').forEach(b => b.style.display = 'none'); }
  else alert('لتثبيت التطبيق: من قائمة المتصفح (⋮) اختر «تثبيت التطبيق» أو «إضافة إلى الشاشة الرئيسية». في الآيفون: زر المشاركة ثم «إضافة إلى الشاشة الرئيسية».');
}

// ===== الخريطة الحديثة (OpenFreeMap + MapLibre) مع رجوع تلقائي للخريطة القديمة عند الفشل =====
const MAPSTYLES = { liberty: 'ملوّنة', positron: 'أبيض هادئ', dark: 'داكنة' };
const MAPOPTS = { minZoom: 3, maxBounds: [[-85, -Infinity], [85, Infinity]], maxBoundsViscosity: 1 };
function addBase(map, withSwitch) {
  const raster = () => L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { attribution: '© OpenStreetMap', maxZoom: 19 }).addTo(map);
  let gl = false; try { const cv = document.createElement('canvas'); gl = !!(cv.getContext('webgl2') || cv.getContext('webgl')); } catch (e) {}
  if (!(window.maplibregl && L.maplibreGL && gl)) return raster();
  let cur = ls('mapstyle') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'liberty');
  if (!MAPSTYLES[cur]) cur = 'liberty';
  const url = k => 'https://tiles.openfreemap.org/styles/' + k;
  let layer, ok = false;
  try { layer = L.maplibreGL({ style: url(cur), attribution: '© <a href="https://openfreemap.org">OpenFreeMap</a> © OpenMapTiles، بيانات © OpenStreetMap' }).addTo(map); } catch (e) { return raster(); }
  const m = layer.getMaplibreMap && layer.getMaplibreMap();
  if (m) m.once('load', () => ok = true);
  setTimeout(() => { if (!ok) { try { map.removeLayer(layer) } catch (e) {} raster(); } }, 15000);
  if (withSwitch) {
    const C = L.control({ position: 'topleft' });
    C.onAdd = () => {
      const b = L.DomUtil.create('button', 'mapsw'); b.textContent = '🎨'; b.title = 'تغيير شكل الخريطة'; b.setAttribute('aria-label', 'تغيير شكل الخريطة');
      L.DomEvent.disableClickPropagation(b);
      b.onclick = () => { const ks = Object.keys(MAPSTYLES); cur = ks[(ks.indexOf(cur) + 1) % ks.length]; sv('mapstyle', cur); try { layer.getMaplibreMap().setStyle(url(cur)); } catch (e) {} if (typeof toast === 'function') toast('الخريطة: ' + MAPSTYLES[cur]); };
      return b;
    };
    C.addTo(map);
  }
  return layer;
}
