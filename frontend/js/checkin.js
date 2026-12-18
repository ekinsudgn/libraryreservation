// QR ile giriş onayı sayfası (checkin.html)
//
// Öğrenci masadaki QR'ı telefon kamerasıyla okutur; kamera bu sayfayı
// "?t=<masa anahtarı>" ile açar. Sayfa açılır açılmaz onay isteği gönderilir:
// QR'ı okutmak "geldim" demek olduğu için ayrıca butona basmak gerekmez.
// Giriş yapılmamışsa requireLogin önce giriş sayfasına, sonra buraya geri getirir.

const ICONS = { success: '✓', info: 'i', error: '!' };

function showResult(kind, title, data = {}) {
  const icon = document.getElementById('icon');
  icon.className = `checkin-icon ${kind}`;
  icon.textContent = ICONS[kind];
  document.getElementById('title').textContent = title;
  document.getElementById('detail').textContent = data.space ? `${data.space} · ${data.floor}. kat` : '';
  document.getElementById('slot').textContent = data.starts_at
    ? `${formatTime(new Date(data.starts_at))} - ${formatTime(new Date(data.ends_at))}` : '';
}

async function checkIn() {
  const token = new URLSearchParams(window.location.search).get('t');
  if (!token) {
    showResult('error', 'QR kod okunamadı. Lütfen masadaki kodu tekrar okutun.');
    return;
  }
  try {
    const data = await api.post('/checkin', { token });
    showResult(data.already ? 'info' : 'success', data.message, data);
  } catch (err) {
    showResult('error', err.message);
  }
}

setupLogout();
requireLogin('student').then(checkIn).catch(() => {});
