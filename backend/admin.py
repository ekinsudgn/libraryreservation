"""Yönetici (kütüphane görevlisi) işlemleri.

  GET  /api/admin/reservations?date=...   o günün bütün rezervasyonları
  POST /api/admin/reservations/<id>/cancel  herhangi bir rezervasyonu iptal (gerekçe zorunlu)
  GET  /api/admin/spaces                  bütün alanlar (kapalılar dahil)
  POST /api/admin/spaces/<id>             alanı rezervasyona aç / kapat
  GET  /api/admin/qr?base=...             masalara yapıştırılacak QR kodları

Hepsi admin_required ile korunur: öğrenci hesabıyla çağrılırsa 403 döner.
"""
import socket
from datetime import date
from urllib.parse import urlsplit

import segno
from flask import Blueprint, request
from psycopg import errors

from .auth import admin_required
from .db import get_db
from .errors import ApiError, from_db_error
from .reservations import iso, parse_date

bp = Blueprint("admin", __name__, url_prefix="/api/admin")


@bp.get("/reservations")
@admin_required
def day_reservations():
    day = parse_date(request.args.get("date"), default=date.today())
    rows = get_db().execute(
        """SELECT d.id, d.space_name, d.space_kind, d.floor, d.starts_at, d.ends_at,
                  d.state, d.cancelled_at, d.cancel_reason, d.cancelled_by,
                  d.checked_in_at, d.check_in_deadline,
                  u.full_name, u.student_no
           FROM reservation_details d
           JOIN users u ON u.id = d.user_id
           WHERE d.starts_at::date = %s
           ORDER BY d.starts_at, d.space_name""",
        (day,),
    ).fetchall()

    summary = {"total": 0, "checked_in": 0, "waiting": 0, "no_show": 0, "cancelled": 0}
    for r in rows:
        # Görevlinin ekranında tek bakışta anlaşılsın diye "katılım" durumu
        if r["state"] == "cancelled":
            r["attendance"] = "no_show" if r["cancelled_by"] == "system" else "cancelled"
        elif r["checked_in_at"]:
            r["attendance"] = "checked_in"
        else:
            r["attendance"] = "waiting"
        summary[r["attendance"]] += 1
        summary["total"] += 1

        r["can_cancel"] = r["state"] in ("upcoming", "ongoing")
        for key in ("starts_at", "ends_at", "cancelled_at", "checked_in_at", "check_in_deadline"):
            r[key] = iso(r[key])

    return {"date": day.isoformat(), "summary": summary, "reservations": rows}


@bp.post("/reservations/<int:reservation_id>/cancel")
@admin_required
def cancel_any(reservation_id):
    reason = str((request.get_json(silent=True) or {}).get("reason") or "").strip()[:200]
    if not reason:
        raise ApiError(400, "Öğrenci görebilsin diye iptal gerekçesi yazın.")

    conn = get_db()
    try:
        row = conn.execute(
            """UPDATE reservations
               SET status = 'cancelled', cancelled_by = 'admin', cancel_reason = %s
               WHERE id = %s RETURNING id""",
            (f"Yönetici: {reason}", reservation_id),
        ).fetchone()
        conn.commit()
    except (errors.RaiseException, errors.CheckViolation) as exc:
        conn.rollback()
        raise from_db_error(exc)
    if not row:
        raise ApiError(404, "Rezervasyon bulunamadı.")
    return {"message": "Rezervasyon iptal edildi; öğrenci geçmişinde gerekçeyi görecek."}


@bp.get("/spaces")
@admin_required
def spaces():
    rows = get_db().execute(
        """SELECT s.id, s.name, s.kind, s.capacity, s.floor, s.is_active,
                  count(r.id) AS upcoming_count
           FROM spaces s
           LEFT JOIN reservations r
                  ON r.space_id = s.id AND r.status = 'active' AND r.ends_at > LOCALTIMESTAMP
           GROUP BY s.id
           ORDER BY s.kind, s.name"""
    ).fetchall()
    return {"spaces": rows}


@bp.post("/spaces/<int:space_id>")
@admin_required
def set_space_active(space_id):
    value = (request.get_json(silent=True) or {}).get("is_active")
    if not isinstance(value, bool):
        raise ApiError(400, "is_active true veya false olmalı.")
    conn = get_db()
    row = conn.execute(
        "UPDATE spaces SET is_active = %s WHERE id = %s RETURNING name",
        (value, space_id),
    ).fetchone()
    conn.commit()
    if not row:
        raise ApiError(404, "Alan bulunamadı.")
    # Kapatmak sadece YENİ rezervasyonu engeller (trigger); mevcutlar yerinde kalır.
    state = "rezervasyona açıldı" if value else "yeni rezervasyonlara kapatıldı"
    return {"message": f"{row['name']} {state}."}


def lan_address():
    """Bilgisayarın yerel ağdaki IP'si (telefonun ulaşacağı adres).
    UDP 'connect' paket göndermez; işletim sistemine sadece hangi ağ
    kartının kullanılacağını sordurur."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("10.255.255.255", 1))
            return s.getsockname()[0]
    except OSError:
        return None


@bp.get("/qr")
@admin_required
def qr_codes():
    """QR'ın içine yazılacak adres telefonun açabileceği bir adres olmalı.
    127.0.0.1 / localhost telefonda telefonun kendisi demek, bu yüzden
    yerel ağ IP'si önerilir. Yönetici sayfada adresi değiştirebilir."""
    here = request.host_url.rstrip("/")
    host = urlsplit(here).hostname
    suggested = here
    if host in ("127.0.0.1", "localhost", "::1"):
        ip = lan_address()
        if ip:
            suggested = here.replace(host, ip, 1)

    base = (request.args.get("base") or suggested).strip().rstrip("/")
    if urlsplit(base).scheme not in ("http", "https") or not urlsplit(base).netloc:
        raise ApiError(400, "Adres http:// veya https:// ile başlamalı (ör. http://192.168.1.20:5000).")

    rows = get_db().execute(
        "SELECT id, name, kind, floor, capacity, is_active, qr_token FROM spaces ORDER BY floor, kind, name"
    ).fetchall()
    for r in rows:
        r["url"] = f"{base}/checkin.html?t={r.pop('qr_token')}"
        # error='m': kodun ~%15'i çizilse/kirlense de okunur
        r["svg"] = segno.make(r["url"], error="m", micro=False).svg_inline(scale=5, border=2)
    return {"base": base, "suggested": suggested,
            "is_local": host in ("127.0.0.1", "localhost", "::1"), "spaces": rows}
