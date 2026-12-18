"""QR ile giriş (check-in) ve 15 dakika kuralının veritabanında çalıştığını gösteren test.

Geçmiş saatlere rezervasyon normalde trigger tarafından engellenir. Testte
"zamanı geri sarmak" için kayıtlar trigger kısa süre devre dışıyken eklenir
(session_replication_role = replica). Bütün test tek bir transaction içinde
çalışır ve sonunda GERİ ALINIR (rollback): veritabanında iz bırakmaz.

Kullanım (proje klasöründen):  python database/giris_testi.py
"""
import sys
from datetime import date, datetime, time, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))  # backend paketini bulabilmek için

from psycopg import errors  # noqa: E402

from backend import db  # noqa: E402

YESTERDAY = date.today() - timedelta(days=1)
TOMORROW = date.today() + timedelta(days=1)
at = lambda d, h, m=0: datetime.combine(d, time(h, m))  # noqa: E731

results = []


def check(title, ok, detail=""):
    results.append(ok)
    print(f"   {title:<62} {'✔' if ok else '✘'}  {detail}")


def expect_error(conn, title, sql, params, contains):
    try:
        with conn.transaction():  # savepoint: hata olursa sadece bu adım geri alınır
            conn.execute(sql, params)
    except errors.RaiseException as exc:
        msg = exc.diag.message_primary
        check(title, contains in msg, f"-> \"{msg}\"")
        return
    check(title, False, "-> hata bekleniyordu ama işlem kabul edildi")


def main():
    conn = db.connect()
    try:
        # Test için geçici kullanıcı ve masa (başka kayıtlarla çakışmasın)
        user = conn.execute(
            """INSERT INTO users (student_no, full_name, email, password_hash)
               VALUES ('GIRISTEST', 'Giriş Testi', 'giris@test.local', 'x') RETURNING id"""
        ).fetchone()["id"]
        space = conn.execute(
            "INSERT INTO spaces (name, kind, capacity, floor) VALUES ('TEST Masa', 'desk', 1, 9) RETURNING id"
        ).fetchone()["id"]

        def add(start, end, created, checked_in=None):
            """Trigger'ı atlayarak (geçmiş tarihli) rezervasyon ekler."""
            conn.execute("SET LOCAL session_replication_role = replica")
            rid = conn.execute(
                """INSERT INTO reservations (user_id, space_id, starts_at, ends_at, created_at, checked_in_at)
                   VALUES (%s, %s, %s, %s, %s, %s) RETURNING id""",
                (user, space, start, end, created, checked_in),
            ).fetchone()["id"]
            conn.execute("SET LOCAL session_replication_role = origin")
            return rid

        status = lambda rid: conn.execute(  # noqa: E731
            "SELECT status, cancelled_by, cancel_reason FROM reservations WHERE id = %s", (rid,)
        ).fetchone()

        # Dün 10-11: gelinmedi.  Dün 11-12: gelindi (10:58'de QR okutuldu).  Dün 12-13: gelinmedi.
        no_show = add(at(YESTERDAY, 10), at(YESTERDAY, 11), at(YESTERDAY, 9))
        came = add(at(YESTERDAY, 11), at(YESTERDAY, 12), at(YESTERDAY, 9), at(YESTERDAY, 10, 58))
        late = add(at(YESTERDAY, 12), at(YESTERDAY, 13), at(YESTERDAY, 9))

        print("\n1) QR okutma (giriş onayı) zaman penceresi")
        conn.execute(
            "INSERT INTO reservations (user_id, space_id, starts_at, ends_at) VALUES (%s, %s, %s, %s)",
            (user, space, at(TOMORROW, 10), at(TOMORROW, 11)),
        )
        expect_error(conn, "Yarınki rezervasyona bugünden QR okutulamaz",
                     """UPDATE reservations SET checked_in_at = LOCALTIMESTAMP
                        WHERE user_id = %s AND starts_at = %s""",
                     (user, at(TOMORROW, 10)), "en erken")
        expect_error(conn, "15 dakika geçtikten sonra QR okutulamaz",
                     "UPDATE reservations SET checked_in_at = LOCALTIMESTAMP WHERE id = %s",
                     (late,), "süresi doldu")
        expect_error(conn, "Giriş onayı ikinci kez değiştirilemez",
                     "UPDATE reservations SET checked_in_at = LOCALTIMESTAMP WHERE id = %s",
                     (came,), "zaten onaylanmış")

        print("\n2) Kim neyi iptal edebilir?")
        expect_error(conn, "Öğrenci başlamış rezervasyonu iptal edemez",
                     "UPDATE reservations SET status = 'cancelled', cancelled_by = 'user' WHERE id = %s",
                     (late,), "Başlamış")
        expect_error(conn, "Yönetici süresi dolmuş rezervasyonu iptal edemez",
                     "UPDATE reservations SET status = 'cancelled', cancelled_by = 'admin' WHERE id = %s",
                     (late,), "Süresi dolmuş")
        expect_error(conn, "Sistem, gelinmiş (QR okutulmuş) rezervasyonu iptal edemez",
                     "UPDATE reservations SET status = 'cancelled', cancelled_by = 'system' WHERE id = %s",
                     (came,), "otomatik")

        print("\n3) 15 dakika kuralı: cancel_no_shows()")
        n = conn.execute("SELECT cancel_no_shows() AS n").fetchone()["n"]
        a, b, c = status(no_show), status(came), status(late)
        check("Gelinmeyen 10:00 rezervasyonu sistem tarafından iptal edildi",
              a["status"] == "cancelled" and a["cancelled_by"] == "system", f"-> \"{a['cancel_reason']}\"")
        check("Gelinmeyen 12:00 rezervasyonu da iptal edildi",
              c["status"] == "cancelled" and c["cancelled_by"] == "system")
        check("QR okutulan 11:00 rezervasyonu aktif kaldı", b["status"] == "active")
        check(f"Fonksiyon iptal sayısını döndürdü ({n})", n >= 2)

        print("\n4) Geç yapılan rezervasyon hemen iptal olmamalı")
        now = conn.execute("SELECT LOCALTIMESTAMP AS t").fetchone()["t"]
        if 8 <= now.hour < 21:
            hour = now.replace(minute=0, second=0, microsecond=0)
            fresh = conn.execute(
                """INSERT INTO reservations (user_id, space_id, starts_at, ends_at)
                   VALUES (%s, %s, %s, %s) RETURNING id""",
                (user, space, hour, hour + timedelta(hours=1)),
            ).fetchone()["id"]
            conn.execute("SELECT cancel_no_shows()")
            check(f"{hour:%H:%M} rezervasyonu {now:%H:%M}'de yapıldı -> 15 dk süresi var, aktif",
                  status(fresh)["status"] == "active")
            conn.execute(
                "UPDATE reservations SET status = 'cancelled', cancelled_by = 'admin' WHERE id = %s", (fresh,)
            )
            check("Yönetici devam eden rezervasyonu iptal edebilir", status(fresh)["status"] == "cancelled")
        else:
            print("   (kütüphane şu an kapalı saatte; bu adım atlandı)")
    finally:
        conn.rollback()  # testin eklediği her şeyi geri al
        conn.close()

    print("\nSONUÇ:", "Tüm testler geçti ✔" if all(results) else "Bazı testler başarısız ✘")


if __name__ == "__main__":
    main()
