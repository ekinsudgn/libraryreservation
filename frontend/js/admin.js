// Yönetici paneli (admin.html)
// Üç sekme: günlük rezervasyonlar, masa/oda aç-kapat, masa QR kodları.

const el = (id) => document.getElementById(id);

// ------------------------------------------------------------------
//  Sekmeler (adres çubuğunda #rezervasyonlar gibi kalır, yenileyince aynı sekme açılır)
// ------------------------------------------------------------------
const PANELS = { reservations: loadReservations, spaces: loadSpaces, qr: loadQr };
let activePanel = 'reservations';

function openPanel(name) {
  if (!PANELS[name]) name = 'reservations';
  activePanel = name;
  document.querySelectorAll('.panel-tabs .tab').forEach((t) => t.classList.toggle('active', t.dataset.panel === name));
  document.querySelectorAll('.panel').forEach((p) => p.classList.toggle('hidden', p.id !== `panel-${name}`));
  history.replaceState(null, '', `#${name}`);
  clearMessages();
  PANELS[name]();
}

document.querySelectorAll('.panel-tabs .tab').forEach((t) => {
  t.addEventListener('click', () => openPanel(t.dataset.panel));
});

// ------------------------------------------------------------------
//  1) Rezervasyonlar
// ------------------------------------------------------------------
const ATTENDANCE = {
  waiting:    { label: 'Bekleniyor', color: '#f59e0b' },
  checked_in: { label: 'Geldi',      color: '#16a34a' },
  no_show:    { label: 'Gelmedi',    color: '#dc2626' },
  cancelled:  { label: 'İptal',      color: '#94a3b8' },
};

let currentDate = toIsoDate(new Date());
let filter = 'all';
let dayData = null;

async function loadReservations() {
  try {
    dayData = await api.get(`/admin/reservations?date=${currentDate}`);
  } catch (err) {
    showMessage(err.message, 'error');
    return;
  }
  renderReservations();
}

function renderReservations() {
  const { summary, reservations } = dayData;
  el('res-title').textContent = formatDay(parseDate(dayData.date));
  el('date-input').value = dayData.date;

  const tiles = [['all', 'Toplam', summary.total, '#1e293b'],
    ...Object.entries(ATTENDANCE).map(([k, a]) => [k, a.label, summary[k], a.color])];
  el('stats').innerHTML = tiles.map(([key, label, n, color]) => `
    <button type="button" class="stat ${filter === key ? 'active' : ''}" data-filter="${key}">
      <strong>${n}</strong><span><i class="dot" style="background:${color}"></i>${label}</span>
    </button>`).join('');

  const rows = reservations.filter((r) => filter === 'all' || r.attendance === filter);
  if (rows.length === 0) {
    el('res-list').innerHTML = `<p class="muted">${reservations.length ? 'Bu filtreye uyan rezervasyon yok.' : 'Bu gün için rezervasyon yok.'}</p>`;
    return;
  }

  el('res-list').innerHTML = `
    <table class="list">
      <thead><tr><th>Saat</th><th>Alan</th><th>Öğrenci</th><th>Katılım</th><th></th></tr></thead>
      <tbody>${rows.map((r) => `
        <tr class="${r.state}">
          <td class="time">${formatTime(new Date(r.starts_at))} - ${formatTime(new Date(r.ends_at))}</td>
          <td>${escapeHtml(r.space_name)} <small>${r.floor}. kat</small></td>
          <td>${escapeHtml(r.full_name)}<br><small>${escapeHtml(r.student_no)}</small></td>
          <td>${attendanceCell(r)}</td>
          <td data-id="${r.id}">${r.can_cancel ? '<button type="button" class="danger cancel-open">İptal et</button>' : ''}</td>
        </tr>`).join('')}
      </tbody>
    </table>`;
}

function attendanceCell(r) {
  const a = ATTENDANCE[r.attendance];
  const badge = `<span class="badge ${r.attendance}">${a.label}</span>`;
  if (r.attendance === 'checked_in') return `${badge}<small class="checkin-hint">${formatTime(new Date(r.checked_in_at))}'de okuttu</small>`;
  if (r.attendance === 'waiting') return `${badge}<small class="checkin-hint">son okutma ${formatTime(new Date(r.check_in_deadline))}</small>`;
  return `${badge}${r.cancel_reason ? `<small class="checkin-hint">${escapeHtml(r.cancel_reason)}</small>` : ''}`;
}

el('stats').addEventListener('click', (e) => {
  const tile = e.target.closest('.stat');
  if (!tile) return;
  filter = filter === tile.dataset.filter ? 'all' : tile.dataset.filter;
  renderReservations();
});

// "İptal et" -> aynı hücrede gerekçe kutusu açılır (öğrenci bu gerekçeyi görecek)
el('res-list').addEventListener('click', async (e) => {
  const cell = e.target.closest('td[data-id]');
  if (!cell) return;
  if (e.target.matches('.cancel-open')) {
    cell.innerHTML = `
      <form class="cancel-inline">
        <input name="reason" placeholder="Gerekçe (öğrenci görecek)" maxlength="180" required>
        <button type="submit" class="danger">Onayla</button>
        <button type="button" class="secondary cancel-close">Vazgeç</button>
      </form>`;
    cell.querySelector('input').focus();
  } else if (e.target.matches('.cancel-close')) {
    renderReservations();
  }
});

el('res-list').addEventListener('submit', async (e) => {
  e.preventDefault();
  const cell = e.target.closest('td[data-id]');
  try {
    const data = await api.post(`/admin/reservations/${cell.dataset.id}/cancel`, {
      reason: e.target.elements.reason.value,
    });
    showMessage(data.message, 'success');
    loadReservations();
  } catch (err) {
    showMessage(err.message, 'error');
  }
});

function shiftDay(days) {
  const d = parseDate(currentDate);
  d.setDate(d.getDate() + days);
  currentDate = toIsoDate(d);
  loadReservations();
}
el('prev-day').addEventListener('click', () => shiftDay(-1));
el('next-day').addEventListener('click', () => shiftDay(1));
el('today').addEventListener('click', () => { currentDate = toIsoDate(new Date()); loadReservations(); });
el('date-input').addEventListener('change', (e) => { if (e.target.value) { currentDate = e.target.value; loadReservations(); } });

// Bugün açıksa her dakika yenile: "Bekleniyor" -> "Gelmedi" geçişleri kendiliğinden görünsün.
// İptal gerekçesi yazılırken yenileyip yazılanı silmeyelim.
setInterval(() => {
  const typing = document.querySelector('.cancel-inline');
  if (activePanel === 'reservations' && currentDate === toIsoDate(new Date()) && !typing) loadReservations();
}, 60_000);

// ------------------------------------------------------------------
//  2) Masalar ve odalar
// ------------------------------------------------------------------
async function loadSpaces() {
  let data;
  try {
    data = await api.get('/admin/spaces');
  } catch (err) {
    showMessage(err.message, 'error');
    return;
  }
  el('space-list').innerHTML = `
    <table class="list">
      <thead><tr><th>Alan</th><th>Tür</th><th>Kat</th><th>Kapasite</th><th>Yaklaşan rezervasyon</th><th>Rezervasyona</th></tr></thead>
      <tbody>${data.spaces.map((s) => `
        <tr class="${s.is_active ? '' : 'inactive'}">
          <td><strong>${escapeHtml(s.name)}</strong></td>
          <td>${s.kind === 'room' ? 'Grup odası' : 'Masa'}</td>
          <td>${s.floor}</td>
          <td>${s.capacity} kişi</td>
          <td>${s.upcoming_count}</td>
          <td>
            <label class="switch">
              <input type="checkbox" aria-label="${escapeHtml(s.name)} rezervasyona açık"
                     data-id="${s.id}" data-name="${escapeHtml(s.name)}"
                     data-upcoming="${s.upcoming_count}" ${s.is_active ? 'checked' : ''}>
              <span class="track"></span><span>${s.is_active ? 'Açık' : 'Kapalı'}</span>
            </label>
          </td>
        </tr>`).join('')}
      </tbody>
    </table>`;
}

el('space-list').addEventListener('change', async (e) => {
  const box = e.target;
  if (!box.matches('input[type=checkbox]')) return;
  const upcoming = Number(box.dataset.upcoming);
  if (!box.checked && upcoming > 0
      && !confirm(`${box.dataset.name} için ${upcoming} yaklaşan rezervasyon var. Alan kapatılsa da bu rezervasyonlar iptal olmaz. Devam edilsin mi?`)) {
    box.checked = true;
    return;
  }
  try {
    const data = await api.post(`/admin/spaces/${box.dataset.id}`, { is_active: box.checked });
    showMessage(data.message, 'success');
  } catch (err) {
    showMessage(err.message, 'error');
  }
  loadSpaces();
});

// ------------------------------------------------------------------
//  3) QR kodları
// ------------------------------------------------------------------
async function loadQr(base) {
  let data;
  try {
    data = await api.get(`/admin/qr${base ? `?base=${encodeURIComponent(base)}` : ''}`);
  } catch (err) {
    showMessage(err.message, 'error');
    return;
  }
  el('qr-base').value = data.base;
  el('qr-help').innerHTML = data.is_local
    ? `Panel bu bilgisayardan (<code>${escapeHtml(window.location.host)}</code>) açıldığı için QR'lara bilgisayarın
       yerel ağ adresi yazıldı. Telefonların bu adrese ulaşabilmesi için sunucuyu <code>python run.py --lan</code>
       ile başlatın ve telefonla aynı Wi-Fi'ye bağlı olun.`
    : 'QR kodlar bu adresi açar. Site başka bir adreste yayınlanırsa adresi değiştirip kodları yeniden yazdırın.';

  el('qr-grid').innerHTML = data.spaces.map((s) => `
    <article class="qr-card">
      <h2>${escapeHtml(s.name)}</h2>
      <p class="meta">${s.floor}. kat · ${s.kind === 'room' ? `Grup odası · ${s.capacity} kişi` : 'Çalışma masası'}
        ${s.is_active ? '' : ' · <span class="closed">Kapalı</span>'}</p>
      ${s.svg}
      <p class="how">Rezervasyonunuz başladığında bu kodu telefonunuzla okutun.
        <strong>15 dakika</strong> içinde okutulmazsa rezervasyon iptal olur.</p>
    </article>`).join('');
}

el('qr-form').addEventListener('submit', (e) => { e.preventDefault(); loadQr(el('qr-base').value); });
el('print').addEventListener('click', () => window.print());

// ------------------------------------------------------------------
setupLogout();
requireLogin('admin').then(() => openPanel(window.location.hash.slice(1))).catch(() => {});
