-- =====================================================================
--  Kütüphane Masa / Grup Odası Rezervasyon Sistemi - Veritabanı Şeması
--  PostgreSQL 12+
--
--  Bu dosya TABLOLARI ve kısıtları kurar. Zamana bağlı kurallar (trigger),
--  fonksiyonlar ve görünüm rules.sql dosyasındadır; init_db.py ikisini sırayla
--  çalıştırır.
--
--  Tüm saatler kütüphanenin yerel saatidir (Europe/Istanbul) ve
--  TIMESTAMP (saat dilimsiz) olarak tutulur.
-- =====================================================================

-- GiST indeksinde "space_id WITH =" kullanabilmek için gerekli eklenti
CREATE EXTENSION IF NOT EXISTS btree_gist;

DROP VIEW  IF EXISTS reservation_details;
DROP TABLE IF EXISTS reservations;
DROP TABLE IF EXISTS spaces;
DROP TABLE IF EXISTS users;
DROP FUNCTION IF EXISTS reservations_guard();

-- ---------------------------------------------------------------------
--  Kullanıcılar
-- ---------------------------------------------------------------------
CREATE TABLE users (
    id            SERIAL       PRIMARY KEY,
    student_no    VARCHAR(20)  NOT NULL UNIQUE,
    full_name     VARCHAR(100) NOT NULL,
    email         VARCHAR(120) NOT NULL UNIQUE,
    password_hash TEXT         NOT NULL,
    -- 'student' = öğrenci (rezervasyon yapar), 'admin' = kütüphane görevlisi.
    -- Yönetici hesapları kayıt formundan açılamaz; init_db.py ile eklenir.
    role          VARCHAR(10)  NOT NULL DEFAULT 'student'
                               CHECK (role IN ('student', 'admin')),
    created_at    TIMESTAMP    NOT NULL DEFAULT LOCALTIMESTAMP
);

-- ---------------------------------------------------------------------
--  Rezerve edilebilir alanlar (çalışma masası veya grup odası)
-- ---------------------------------------------------------------------
CREATE TABLE spaces (
    id        SERIAL      PRIMARY KEY,
    name      VARCHAR(50) NOT NULL UNIQUE,
    kind      VARCHAR(10) NOT NULL CHECK (kind IN ('desk', 'room')),
    capacity  SMALLINT    NOT NULL CHECK (capacity > 0),
    floor     SMALLINT    NOT NULL,
    is_active BOOLEAN     NOT NULL DEFAULT TRUE,
    -- Masaya yapıştırılan QR kodun içindeki tahmin edilemez anahtar.
    -- QR'da masa id'si yerine bu anahtar olduğu için masada olmayan biri
    -- adresi tahmin ederek "geldim" diyemez.
    qr_token  VARCHAR(32) NOT NULL UNIQUE
                          DEFAULT md5(random()::text || clock_timestamp()::text)
);

-- ---------------------------------------------------------------------
--  Rezervasyonlar
--  Kayıtlar asla silinmez; iptal edilen rezervasyon status='cancelled'
--  olarak kalır. Böylece kullanıcının geçmişi korunur.
-- ---------------------------------------------------------------------
CREATE TABLE reservations (
    id            SERIAL       PRIMARY KEY,
    user_id       INT          NOT NULL REFERENCES users(id)  ON DELETE RESTRICT,
    space_id      INT          NOT NULL REFERENCES spaces(id) ON DELETE RESTRICT,
    starts_at     TIMESTAMP    NOT NULL,
    ends_at       TIMESTAMP    NOT NULL,
    status        VARCHAR(10)  NOT NULL DEFAULT 'active'
                               CHECK (status IN ('active', 'cancelled')),
    created_at    TIMESTAMP    NOT NULL DEFAULT LOCALTIMESTAMP,
    cancelled_at  TIMESTAMP,
    cancel_reason VARCHAR(200),
    -- Kim iptal etti: öğrencinin kendisi, yönetici ya da sistem
    -- (15 dakika içinde QR okutulmadığı için otomatik iptal)
    cancelled_by  VARCHAR(10)  CHECK (cancelled_by IN ('user', 'admin', 'system')),
    -- Öğrenci masadaki QR'ı okuttuğu an (gelişi onaylandı)
    checked_in_at TIMESTAMP,

    -- Bitiş başlangıçtan sonra olmalı
    CONSTRAINT chk_order          CHECK (ends_at > starts_at),
    -- Saatlik rezervasyon: başlangıç ve bitiş tam saat olmalı (10:00, 11:00 ...)
    CONSTRAINT chk_full_hours     CHECK (date_trunc('hour', starts_at) = starts_at
                                     AND date_trunc('hour', ends_at)   = ends_at),
    -- Tek seferde en fazla 4 saat
    CONSTRAINT chk_max_duration   CHECK (ends_at - starts_at <= INTERVAL '4 hours'),
    -- Çalışma saatleri 08:00 - 22:00, aynı gün içinde
    CONSTRAINT chk_opening_hours  CHECK (starts_at::time >= TIME '08:00'
                                     AND ends_at::time   <= TIME '22:00'
                                     AND ends_at::date    = starts_at::date),
    -- İptal bilgisi yalnızca iptal edilmiş kayıtta bulunur
    CONSTRAINT chk_cancel_fields  CHECK ((status = 'cancelled') = (cancelled_at IS NOT NULL)
                                     AND (status = 'cancelled') = (cancelled_by IS NOT NULL)),

    -- *** ÇAKIŞMA ENGELİ ***
    -- Aynı alan için, aktif rezervasyonların [başlangıç, bitiş) aralıkları
    -- kesişemez. '[)' sayesinde 10-12 ile 12-14 çakışma sayılmaz.
    -- İptal edilenler (status='cancelled') kontrole dahil değildir, yani
    -- iptal edilen saat tekrar rezerve edilebilir.
    CONSTRAINT no_space_overlap EXCLUDE USING gist (
        space_id                              WITH =,
        tsrange(starts_at, ends_at, '[)')     WITH &&
    ) WHERE (status = 'active'),

    -- Bir kullanıcı aynı saatte iki farklı yerde rezervasyon tutamaz
    CONSTRAINT no_user_overlap EXCLUDE USING gist (
        user_id                               WITH =,
        tsrange(starts_at, ends_at, '[)')     WITH &&
    ) WHERE (status = 'active')
);

CREATE INDEX idx_reservations_user ON reservations (user_id, starts_at DESC);
-- Otomatik iptal taraması (cancel_no_shows) sadece bu küçük kümeye bakar
CREATE INDEX idx_reservations_pending_checkin ON reservations (starts_at)
    WHERE status = 'active' AND checked_in_at IS NULL;
