# Kütüphane Masa / Grup Odası Rezervasyon Sistemi

Üniversite kütüphanesindeki çalışma masalarının ve grup odalarının saatlik olarak
rezerve edildiği web tabanlı sistem.

**Proje isterleri**
1. Masa ve grup odaları saatlik olarak rezerve edilebilmeli.
2. Aynı masa için aynı saat diliminde çakışan rezervasyonlar **veritabanı seviyesinde** engellenmeli.
3. Kullanıcılar geçmiş ve aktif rezervasyonlarını görebilmeli, iptal edebilmeli.

**Ek özellikler (sürüm 2)**
- **Öğrenci / Yönetici girişi:** Giriş sayfasında iki sekme var. Yönetici (kütüphane görevlisi)
  paneli: günün bütün rezervasyonları, gerekçeli iptal, masa aç/kapat, masa QR kodları.
- **Masada QR ile giriş onayı:** Her masada bir QR var. Öğrenci gelince telefonuyla okutur.
- **15 dakika kuralı:** Rezervasyon başladıktan sonraki 15 dakika içinde QR okutulmazsa
  rezervasyon otomatik iptal edilir ve masa başkalarına açılır.

## Proje üç parçadan oluşuyor

```
kutuphane-rezervasyon/
│
├── database/            1. KİŞİ  –  Veritabanı (PostgreSQL)
│   ├── schema.sql           tablolar ve kısıtlar
│   ├── rules.sql            trigger, görünüm, 15 dk kuralı fonksiyonu
│   ├── seed.sql             örnek masa ve odalar
│   ├── init_db.py           veritabanını sıfırdan kurar
│   ├── migrate.py           mevcut veritabanını veri silmeden günceller
│   ├── migrate_v2.sql       (sürüm 2 güncellemesi)
│   ├── cakisma_testi.py     çakışma engelini kanıtlayan test
│   └── giris_testi.py       QR girişi ve 15 dk kuralını kanıtlayan test
│
├── backend/             2. KİŞİ  –  Sunucu tarafı (Python / Flask, JSON API)
│   ├── app.py               uygulamayı kurar, parçaları birleştirir
│   ├── auth.py              kayıt, giriş, çıkış
│   ├── reservations.py      doluluk, rezervasyon, iptal, QR ile giriş
│   ├── admin.py             yönetici paneli API'si, QR üretimi
│   ├── errors.py            hata mesajları ve HTTP kodları
│   ├── db.py                veritabanı bağlantısı
│   └── config.py            ayarlar (çalışma saatleri, limitler)
│
├── frontend/            3. KİŞİ  –  Kullanıcı arayüzü (HTML / CSS / JavaScript)
│   ├── index.html           giriş ve kayıt sayfası
│   ├── reserve.html         doluluk tablosu ve rezervasyon formu
│   ├── my.html              rezervasyonlarım (aktif / geçmiş, iptal)
│   ├── checkin.html         masadaki QR okutulunca telefonda açılan sayfa
│   ├── admin.html           yönetici paneli
│   ├── css/style.css
│   └── js/                  api.js, ui.js, login.js, reserve.js, my.js, checkin.js, admin.js
│
├── run.py               uygulamayı başlatır
└── requirements.txt     Python paketleri
```

Her klasörün içinde, o kısmı sunacak kişi için ayrıca bir **README.md** var:
dosyaların ne yaptığı, sunumda neyin anlatılacağı ve hocanın sorabileceği sorular.

## Parçalar birbiriyle nasıl konuşuyor?

```
 Tarayıcı (frontend)            Sunucu (backend)                 Veritabanı (database)
 ───────────────────            ─────────────────                ─────────────────────
 reserve.js                     reservations.py                  reservations tablosu
   "Rezerve Et" tıklandı
   api.post('/reservations') ──► POST /api/reservations
                                  oturumu kontrol et
                                  INSERT INTO reservations ──────► EXCLUDE kısıtı kontrol eder
                                                                    • boşsa  -> kaydeder
                                                                    • doluysa -> hata verir
                                ◄─ 201 Created   veya  409 Conflict
   mesajı göster, tabloyu  ◄────  {"message": ...} / {"error": ...}
   yeniden çiz
```

- Frontend veritabanını hiç görmez, sadece backend'in `/api/...` adreslerine istek atar.
- Backend HTML üretmez, sadece JSON döndürür.
- Çakışma kararını backend değil **veritabanı** verir. İki kişi aynı anda aynı masayı
  istese bile yalnızca biri kaydedilir.

## Kurulum ve çalıştırma

Gerekenler: Python 3.12, PostgreSQL 16 (servis çalışıyor olmalı).

Proje klasöründe (`kutuphane-rezervasyon`) sırasıyla:

```
pip install -r requirements.txt
python database/init_db.py
python run.py
```

Tarayıcıda **http://127.0.0.1:5000** adresini açın.

| Hesap | Sekme | Kullanıcı | Şifre |
|---|---|---|---|
| Demo öğrenci | Öğrenci | `20230001` | `demo1234` |
| Demo yönetici | Yönetici | `admin` | `admin1234` |

Testleri çalıştırmak için:
```
python database/cakisma_testi.py
python database/giris_testi.py
```

**Daha önce kurulmuş bir veritabanınız varsa** (sürüm 1), `init_db.py` yerine şunu çalıştırın;
kullanıcılar ve rezervasyonlar silinmeden yeni sütunlar ve kurallar eklenir:
```
python database/migrate.py
```

**Telefonla QR okutmak için** sunucuyu yerel ağa açık başlatın:
```
python run.py --lan
```
Telefon ve bilgisayar aynı Wi-Fi'de olmalı. Ekrana yazılan `http://192.168.x.x:5000` adresi
QR'lara yazılır (Yönetici → QR Kodları → Yazdır). Windows güvenlik duvarı sorarsa
"Özel ağlar" için izin verin. Bu modda hata ayıklayıcı güvenlik için kapalıdır.

> `init_db.py` tabloları silip yeniden kurar; tüm rezervasyonlar silinir.
> Veritabanı şifresi farklıysa önce `DATABASE_URL` ortam değişkenini ayarlayın:
> `set DATABASE_URL=postgresql://postgres:SIFRE@localhost:5432/kutuphane`

> Giriş yaparken "Veritabanına bağlanılamıyor" mesajı çıkarsa PostgreSQL servisi
> kapalıdır: Win + R → `services.msc` → **postgresql-x64-16** → Başlat.

## Sunum akışı önerisi

| Sıra | Kim | Konu | Süre |
|---|---|---|---|
| 1 | Herkes / 1. kişi | Problem ve isterler, genel mimari (yukarıdaki şema) | 2 dk |
| 2 | 1. kişi | Veritabanı tasarımı, EXCLUDE kısıtı, trigger'lar, **çakışma testi canlı** | 5 dk |
| 3 | 2. kişi | API uçları, bir isteğin yolculuğu, hata kodları | 5 dk |
| 4 | 3. kişi | Arayüz, **canlı demo**: giriş → rezervasyon → çakışma uyarısı → iptal | 5 dk |
| 5 | Herkes | Sorular | – |

**Canlı demo senaryosu (3. kişi):**
1. Demo hesapla giriş yap.
2. Tablodan boş bir hücreye tıkla, 2 saat seç, "Rezerve Et". Hücreler maviye döner.
3. Aynı masa ve saati tekrar dene. "Bu alan dolu" uyarısı çıkar (bu uyarıyı veritabanı üretir).
4. "Rezervasyonlarım" sayfasına geç, neden yazarak iptal et. Kayıt "Geçmiş" bölümüne geçer.
5. Rezervasyon sayfasına dön; iptal edilen saatin tekrar boş göründüğünü göster.

**Sürüm 2 demosu (QR ve yönetici):**
1. Öğrenci olarak şu anki saat için bir masa ayır. "Rezervasyonlarım"da "QR'ı en geç 10:15'e kadar okutun" yazar.
2. Telefonla o masanın QR'ını okut (önceden yazdırılmış ya da ekranda açık). Telefonda
   giriş yap → yeşil onay ekranı. "Rezervasyonlarım"da "Giriş 10:03'te onaylandı" görünür.
3. Başka bir masanın QR'ını okut → "Bu masada size ait aktif rezervasyon yok".
4. Yönetici sekmesinden gir: günün listesinde kim geldi, kim bekleniyor görünür.
   Kutulara tıklayınca liste süzülür. Bir rezervasyonu gerekçe yazarak iptal et.
5. 15 dakika kuralını beklemeden göstermek için: `python database/giris_testi.py`.
