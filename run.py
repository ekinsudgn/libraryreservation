"""Uygulamayı başlatır.

  python run.py         ->  sadece bu bilgisayardan:  http://127.0.0.1:5000
  python run.py --lan   ->  aynı Wi-Fi'deki telefonlar da açabilir
                            (masadaki QR'ı telefonla okutmak için gerekir)

--lan modunda hata ayıklayıcı (debug) kapatılır: debug sayfası tarayıcıdan
Python kodu çalıştırmaya izin verdiği için ağa açık bir sunucuda açık
bırakılmamalıdır.
"""
import sys

from backend.admin import lan_address
from backend.app import create_app

app = create_app()

if __name__ == "__main__":
    if "--lan" in sys.argv:
        ip = lan_address() or "<bilgisayarın-IP-adresi>"
        print(f" * Telefonlar için adres: http://{ip}:5000")
        print(" * Windows güvenlik duvarı izin sorarsa 'Özel ağlar' için izin verin.")
        app.run(host="0.0.0.0", port=5000, debug=False)
    else:
        app.run(debug=True)
