-- =====================================================================
--  Kurallar: fonksiyonlar, trigger ve görünüm
--
--  Tekrar tekrar çalıştırılabilir (CREATE OR REPLACE). Hem sıfırdan kurulumda
--  (init_db.py) hem de mevcut veritabanını güncellerken (migrate.py) kullanılır.
-- =====================================================================

DROP VIEW    IF EXISTS reservation_details;
DROP TRIGGER IF EXISTS trg_reservations_guard ON reservations;

-- ---------------------------------------------------------------------
--  Zamana bağlı kurallar (CHECK içinde now() kullanılamadığı için trigger)
-- ---------------------------------------------------------------------
-- Öğrencinin gelip QR okutması gereken son an.
-- Normalde başlangıç + 15 dk. Ama 10:40'ta 10:00-12:00 için rezervasyon yapan
-- birinin süresi daha yapar yapmaz dolmasın diye, geç yapılan rezervasyonda
-- süre oluşturulma anından itibaren sayılır.
CREATE OR REPLACE FUNCTION check_in_deadline(starts_at TIMESTAMP, created_at TIMESTAMP)
RETURNS TIMESTAMP LANGUAGE sql IMMUTABLE AS $$
    SELECT GREATEST(starts_at, created_at) + INTERVAL '15 minutes'
$$;

CREATE OR REPLACE FUNCTION reservations_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.starts_at < date_trunc('hour', LOCALTIMESTAMP) THEN
            RAISE EXCEPTION 'Geçmiş bir saat için rezervasyon yapılamaz.';
        END IF;
        IF NEW.starts_at > LOCALTIMESTAMP + INTERVAL '14 days' THEN
            RAISE EXCEPTION 'En fazla 14 gün sonrasına rezervasyon yapılabilir.';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM spaces WHERE id = NEW.space_id AND is_active) THEN
            RAISE EXCEPTION 'Bu alan şu anda rezervasyona kapalı.';
        END IF;
        NEW.status        := 'active';
        NEW.cancelled_at  := NULL;
        NEW.cancel_reason := NULL;
        NEW.cancelled_by  := NULL;
        NEW.checked_in_at := NULL;
        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN
        -- Rezervasyonun kendisi değiştirilemez; sadece iptal edilebilir
        IF NEW.user_id   <> OLD.user_id  OR NEW.space_id <> OLD.space_id
        OR NEW.starts_at <> OLD.starts_at OR NEW.ends_at <> OLD.ends_at THEN
            RAISE EXCEPTION 'Rezervasyon bilgileri değiştirilemez; iptal edip yeniden oluşturun.';
        END IF;

        IF OLD.status = 'cancelled' THEN
            RAISE EXCEPTION 'Bu rezervasyon zaten iptal edilmiş.';
        END IF;

        -- Giriş onayı (QR okutma): sadece bir kez ve sadece izin verilen aralıkta.
        -- Aralık: başlangıçtan 15 dk önce  ->  check_in_deadline (başlangıç + 15 dk)
        IF NEW.checked_in_at IS DISTINCT FROM OLD.checked_in_at THEN
            IF OLD.checked_in_at IS NOT NULL THEN
                RAISE EXCEPTION 'Bu rezervasyon için giriş zaten onaylanmış.';
            END IF;
            IF NEW.status <> 'active' THEN
                RAISE EXCEPTION 'İptal edilmiş rezervasyon için giriş yapılamaz.';
            END IF;
            IF LOCALTIMESTAMP < OLD.starts_at - INTERVAL '15 minutes' THEN
                RAISE EXCEPTION 'Giriş en erken rezervasyon başlamadan 15 dakika önce yapılabilir.';
            END IF;
            IF LOCALTIMESTAMP > check_in_deadline(OLD.starts_at, OLD.created_at) THEN
                RAISE EXCEPTION 'Giriş süresi doldu; rezervasyon başladıktan sonraki 15 dakika içinde QR okutulmalıydı.';
            END IF;
            NEW.checked_in_at := LOCALTIMESTAMP;
        END IF;

        IF NEW.status = 'cancelled' THEN
            NEW.cancelled_by := COALESCE(NEW.cancelled_by, 'user');
            IF NEW.cancelled_by = 'user' AND OLD.starts_at <= LOCALTIMESTAMP THEN
                -- Öğrenci sadece henüz başlamamış rezervasyonunu iptal edebilir
                RAISE EXCEPTION 'Başlamış veya geçmiş bir rezervasyon iptal edilemez.';
            ELSIF NEW.cancelled_by = 'admin' AND OLD.ends_at <= LOCALTIMESTAMP THEN
                -- Yönetici devam eden rezervasyonu da iptal edebilir, bitmişi edemez
                RAISE EXCEPTION 'Süresi dolmuş bir rezervasyon iptal edilemez.';
            ELSIF NEW.cancelled_by = 'system'
              AND (OLD.checked_in_at IS NOT NULL
                   OR LOCALTIMESTAMP <= check_in_deadline(OLD.starts_at, OLD.created_at)) THEN
                -- Sistem sadece gelinmeyen (QR okutulmayan) ve süresi geçmiş olanı iptal eder
                RAISE EXCEPTION 'Bu rezervasyon otomatik olarak iptal edilemez.';
            END IF;
            NEW.cancelled_at := LOCALTIMESTAMP;
        END IF;
        RETURN NEW;

    ELSIF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Rezervasyon kayıtları silinemez; iptal edilmelidir.';
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER trg_reservations_guard
BEFORE INSERT OR UPDATE OR DELETE ON reservations
FOR EACH ROW EXECUTE FUNCTION reservations_guard();

-- ---------------------------------------------------------------------
--  Geçmiş / aktif ayrımı için görünüm
--    upcoming  : henüz başlamamış  (iptal edilebilir)
--    ongoing   : şu an devam ediyor
--    completed : süresi dolmuş     (geçmiş)
--    cancelled : iptal edilmiş     (geçmiş)
-- ---------------------------------------------------------------------
CREATE VIEW reservation_details AS
SELECT r.id, r.user_id, r.space_id, r.starts_at, r.ends_at, r.status,
       r.created_at, r.cancelled_at, r.cancel_reason, r.cancelled_by,
       r.checked_in_at, check_in_deadline(r.starts_at, r.created_at) AS check_in_deadline,
       s.name AS space_name, s.kind AS space_kind, s.floor, s.capacity,
       CASE
           WHEN r.status = 'cancelled'        THEN 'cancelled'
           WHEN r.ends_at   <= LOCALTIMESTAMP THEN 'completed'
           WHEN r.starts_at <= LOCALTIMESTAMP THEN 'ongoing'
           ELSE 'upcoming'
       END AS state
FROM reservations r
JOIN spaces s ON s.id = r.space_id;

-- ---------------------------------------------------------------------
--  15 dakika kuralı: gelinmeyen rezervasyonları otomatik iptal eder
--
--  Başlangıçtan (geç yapılan rezervasyonda oluşturulmadan) sonraki
--  15 dakika içinde QR okutulmayan aktif rezervasyonlar iptal edilir ve
--  masa başkalarına açılır. Backend bu fonksiyonu her API isteğinden önce
--  çağırır; böylece ekranda görülen bilgi her zaman günceldir.
--  Kaç rezervasyonun iptal edildiğini döndürür.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION cancel_no_shows() RETURNS integer
LANGUAGE sql AS $$
    WITH cancelled AS (
        UPDATE reservations
           SET status        = 'cancelled',
               cancelled_by  = 'system',
               cancel_reason = 'Gelinmedi: 15 dakika içinde QR okutulmadı'
         WHERE status = 'active'
           AND checked_in_at IS NULL
           AND check_in_deadline(starts_at, created_at) < LOCALTIMESTAMP
        RETURNING 1
    )
    SELECT count(*)::int FROM cancelled
$$;
