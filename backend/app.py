"""Flask uygulamasını kurar.

- /api/...  adresleri: backend (JSON API)
- diğer adresler: frontend klasöründeki statik dosyalar (HTML, CSS, JS)

Ön yüz ve API aynı adresten sunulduğu için tarayıcı oturum çerezini
API isteklerine otomatik ekler; ayrıca CORS ayarı gerekmez.

15 dakika kuralı: her API isteğinden önce veritabanındaki cancel_no_shows()
çağrılır. Böylece süresi geçmiş ve QR okutulmamış rezervasyonlar, biri
ekrana bakmadan hemen önce iptal edilmiş olur; ayrı bir zamanlayıcı
(cron, arka plan iş parçacığı) gerekmez.
"""
from pathlib import Path

from flask import Flask, request

from . import admin, auth, config, db, reservations
from .errors import register_error_handlers

FRONTEND_DIR = Path(__file__).resolve().parent.parent / "frontend"


def create_app():
    app = Flask(__name__, static_folder=str(FRONTEND_DIR), static_url_path="")
    app.secret_key = config.SECRET_KEY
    app.json.ensure_ascii = False  # Türkçe karakterler JSON'da okunur kalsın

    app.register_blueprint(auth.bp)
    app.register_blueprint(reservations.bp)
    app.register_blueprint(admin.bp)
    register_error_handlers(app)
    app.teardown_appcontext(db.close_db)

    @app.before_request
    def cancel_no_shows():
        if request.path.startswith("/api/"):
            conn = db.get_db()
            conn.execute("SELECT cancel_no_shows()")
            conn.commit()

    @app.get("/")
    def index():
        return app.send_static_file("index.html")

    return app
