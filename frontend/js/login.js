// Giriş / kayıt sayfası (index.html)
//
// Üstte "Öğrenci" / "Yönetici" seçimi var. Seçilen rol giriş isteğiyle
// birlikte gönderilir; backend hesabın gerçek rolüyle karşılaştırır.
// Öğrenci için ayrıca "Giriş Yap" / "Kayıt Ol" sekmeleri var.

const card = document.getElementById('login-card');
const loginForm = document.getElementById('login-form');
const registerForm = document.getElementById('register-form');

const ROLE_TEXT = {
  student: {
    title: 'Öğrenci Girişi',
    lead: 'Çalışma masası veya grup odası ayırmak için giriş yapın.',
    idLabel: 'Öğrenci No',
    button: 'Öğrenci olarak giriş yap',
  },
  admin: {
    title: 'Yönetici Girişi',
    lead: 'Rezervasyonları, alanları ve masa QR kodlarını yönetin.',
    idLabel: 'Personel No',
    button: 'Yönetici olarak giriş yap',
  },
};

// QR okutup giriş sayfasına düşen öğrenciyi, giriş yaptıktan sonra
// geldiği sayfaya (checkin.html?t=...) geri göndeririz. Sadece kendi
// sitemizdeki basit bir sayfa adresine izin veriyoruz (başka siteye yönlendirme olmasın).
const next = new URLSearchParams(window.location.search).get('next');
const SAFE_NEXT = /^[a-z]+\.html(\?[\w=&.-]*)?$/;

function destination(user) {
  if (user.role === 'student' && next && SAFE_NEXT.test(next)) return next;
  return HOME_PAGE[user.role];
}

let role = 'student';

function setRole(newRole) {
  role = newRole;
  const text = ROLE_TEXT[role];
  card.dataset.role = role;
  document.querySelectorAll('.role-option').forEach((b) => {
    const on = b.dataset.role === role;
    b.classList.toggle('active', on);
    b.setAttribute('aria-selected', on);
  });
  document.getElementById('login-title').textContent = text.title;
  document.getElementById('login-lead').textContent = text.lead;
  document.getElementById('id-label').textContent = text.idLabel;
  document.getElementById('login-button').textContent = text.button;
  document.getElementById('student-tabs').classList.toggle('hidden', role === 'admin');
  document.getElementById('admin-note').classList.toggle('hidden', role !== 'admin');
  showTab('login');
  localStorage.setItem('lastRole', role);
}

function showTab(name) {
  document.querySelectorAll('#student-tabs .tab').forEach((t) => t.classList.toggle('active', t.dataset.tab === name));
  loginForm.classList.toggle('hidden', name !== 'login');
  registerForm.classList.toggle('hidden', name !== 'register');
}

document.querySelectorAll('.role-option').forEach((b) => {
  b.addEventListener('click', () => { clearMessages(); setRole(b.dataset.role); loginForm.elements.student_no.focus(); });
});
document.querySelectorAll('#student-tabs .tab').forEach((tab) => {
  tab.addEventListener('click', () => { clearMessages(); showTab(tab.dataset.tab); });
});

// QR'dan geldiyse öğrenci sekmesi; değilse en son kullanılan sekme
setRole(next ? 'student' : (localStorage.getItem('lastRole') === 'admin' ? 'admin' : 'student'));
if (next && next.startsWith('checkin.html')) {
  showMessage('Masadaki QR kodu okuttunuz. Gelişinizi onaylamak için öğrenci hesabınızla giriş yapın.', 'info');
}

// Zaten giriş yapılmışsa doğrudan kendi sayfasına geç
api.get('/auth/me').then(({ user }) => { window.location.href = destination(user); }).catch(() => {});

loginForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const form = new FormData(loginForm);
  try {
    const { user } = await api.post('/auth/login', {
      student_no: form.get('student_no'),
      password: form.get('password'),
      role,
    });
    window.location.href = destination(user);
  } catch (err) {
    showMessage(err.message, 'error');
  }
});

registerForm.addEventListener('submit', async (e) => {
  e.preventDefault();
  const form = new FormData(registerForm);
  try {
    const data = await api.post('/auth/register', Object.fromEntries(form));
    registerForm.reset();
    showTab('login');
    loginForm.elements.student_no.value = form.get('student_no');
    showMessage(data.message, 'success');
  } catch (err) {
    showMessage(err.message, 'error');
  }
});
