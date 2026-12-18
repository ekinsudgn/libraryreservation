-- =====================================================================
--  Sürüm 2 güncellemesi: yönetici rolü, masa QR kodu, giriş onayı (check-in)
--  ve 15 dakika içinde gelinmeyen rezervasyonun otomatik iptali.
--
--  Mevcut veritabanındaki kullanıcıları ve rezervasyonları SİLMEDEN uygular.
--  (Sıfırdan kurulumda buna gerek yok; schema.sql zaten güncel.)
--  Kullanım:  python database/migrate.py
-- =====================================================================

-- 1) Kullanıcı rolü
ALTER TABLE users ADD COLUMN IF NOT EXISTS role VARCHAR(10) NOT NULL DEFAULT 'student';
ALTER TABLE users DROP CONSTRAINT IF EXISTS users_role_check;
ALTER TABLE users ADD CONSTRAINT users_role_check CHECK (role IN ('student', 'admin'));

-- 2) Masa QR anahtarı (mevcut her masaya otomatik, farklı bir değer verilir)
ALTER TABLE spaces ADD COLUMN IF NOT EXISTS qr_token VARCHAR(32) NOT NULL
    DEFAULT md5(random()::text || clock_timestamp()::text);
ALTER TABLE spaces DROP CONSTRAINT IF EXISTS spaces_qr_token_key;
ALTER TABLE spaces ADD CONSTRAINT spaces_qr_token_key UNIQUE (qr_token);

-- 3) Rezervasyon: kim iptal etti, ne zaman giriş yapıldı
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS cancelled_by  VARCHAR(10);
ALTER TABLE reservations ADD COLUMN IF NOT EXISTS checked_in_at TIMESTAMP;

-- Bu sürümden önce QR okutma yoktu. Eski kayıtlar "gelinmedi" sayılmasın diye
-- süresi geçmiş olanları geldi kabul ediyoruz; eski iptaller öğrenciye yazılır.
-- (Trigger bu toplu düzeltmeye izin vermeyeceği için kısa süre kapatılır.)
ALTER TABLE reservations DISABLE TRIGGER trg_reservations_guard;
UPDATE reservations SET cancelled_by = 'user'
 WHERE status = 'cancelled' AND cancelled_by IS NULL;
UPDATE reservations SET checked_in_at = GREATEST(starts_at, created_at)
 WHERE status = 'active' AND checked_in_at IS NULL
   AND GREATEST(starts_at, created_at) + INTERVAL '15 minutes' < LOCALTIMESTAMP;
ALTER TABLE reservations ENABLE TRIGGER trg_reservations_guard;

ALTER TABLE reservations DROP CONSTRAINT IF EXISTS reservations_cancelled_by_check;
ALTER TABLE reservations ADD CONSTRAINT reservations_cancelled_by_check
    CHECK (cancelled_by IN ('user', 'admin', 'system'));
ALTER TABLE reservations DROP CONSTRAINT chk_cancel_fields;
ALTER TABLE reservations ADD CONSTRAINT chk_cancel_fields
    CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL)
       AND (status = 'cancelled') = (cancelled_by IS NOT NULL));

CREATE INDEX IF NOT EXISTS idx_reservations_pending_checkin ON reservations (starts_at)
    WHERE status = 'active' AND checked_in_at IS NULL;

-- 4) Fonksiyonlar, trigger ve görünüm: rules.sql'deki güncel hâlleri
--    migrate.py tarafından rules.sql çalıştırılarak yeniden oluşturulur.
