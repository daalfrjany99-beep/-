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
  if (/column|schema cache|does not exist/i.test(m)) return 'قاعدة البيانات تحتاج تحديثاً: شغّل ملف setup3.sql في Supabase';
  if (/rate limit/i.test(m)) return 'محاولات كثيرة، انتظر قليلاً ثم أعد المحاولة';
  return m;
};
if (typeof SB_URL === 'undefined' || SB_URL.includes('PROJECT_ID')) alert('ملف config.js ناقص أو غير معدّل');
const SB = (typeof supabase !== 'undefined') ? supabase.createClient(SB_URL, SB_KEY) : null;

// عرض أي خطأ برمجي على الشاشة بدل صفحة فاضية (للتشخيص)
addEventListener('error', e => { const d = document.createElement('div'); d.style.cssText = 'position:fixed;z-index:99999;bottom:10px;left:10px;right:10px;background:#d8432f;color:#fff;padding:12px;border-radius:12px;font:14px sans-serif;direction:ltr;word-break:break-all'; d.textContent = 'Error: ' + (e.message || e.error) + ' (' + (e.filename || '').split('/').pop() + ':' + e.lineno + ')'; document.body && document.body.appendChild(d); });
