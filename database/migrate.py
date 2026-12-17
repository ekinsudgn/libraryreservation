"""Mevcut veritabanını en güncel sürüme getirir; VERİ SİLMEZ.

init_db.py'den farkı: tabloları silip baştan kurmaz. Kullanıcılar ve
rezervasyonlar korunur, sadece yeni sütunlar / kurallar eklenir.
Birden fazla kez çalıştırmak zararsızdır.

Kullanım (proje klasöründen):  python database/migrate.py
"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))  # backend paketini bulabilmek için

from backend import db  # noqa: E402
from init_db import ADMIN_NO, ADMIN_PASSWORD, add_admin  # noqa: E402


def main():
    with db.connect() as conn:  # tek transaction: hata olursa hiçbir şey değişmez
        conn.execute((HERE / "migrate_v2.sql").read_text(encoding="utf-8"))
        conn.execute((HERE / "rules.sql").read_text(encoding="utf-8"))
        add_admin(conn)
    print("Veritabanı güncellendi (mevcut veriler korundu).")
    print(f"Yönetici girişi -> personel no: {ADMIN_NO}  şifre: {ADMIN_PASSWORD}")


if __name__ == "__main__":
    main()
