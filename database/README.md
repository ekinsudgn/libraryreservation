# 1. Kısım – Veritabanı (PostgreSQL)

Projenin en kritik isteri olan "çakışan rezervasyonların veritabanı seviyesinde
engellenmesi" bu klasörde çözülüyor.

## Dosyalar

| Dosya | Ne yapar |
|---|---|
| `schema.sql` | Tabloları ve kısıtları oluşturur |
| `rules.sql` | Trigger, görünüm ve fonksiyonlar (`check_in_deadline`, `cancel_no_shows`). Tekrar çalıştırılabilir. |
| `seed.sql` | 10 masa ve 3 grup odası ekler |
| `init_db.py` | Veritabanını sıfırdan kurar, demo öğrenci ve demo yönetici ekler |
| `migrate.py` + `migrate_v2.sql` | Mevcut veritabanını **veri silmeden** sürüm 2'ye günceller |
| `cakisma_testi.py` | 10 kullanıcının aynı anda aynı masayı istediği testi çalıştırır |
| `giris_testi.py` | QR giriş penceresini, kimin neyi iptal edebileceğini ve 15 dk kuralını test eder |

## Tablolar

```
users (1) ──────< reservations >────── (1) spaces
```

| Tablo | Önemli sütunlar |
|---|---|
| `users` | `student_no` (benzersiz; yöneticide personel no), `full_name`, `email` (benzersiz), `password_hash`, `role` (`student` / `admin`) |
| `spaces` | `name`, `kind` (`desk` = masa, `room` = grup odası), `capacity`, `floor`, `is_active`, `qr_token` (QR'daki tahmin edilemez anahtar) |
| `reservations` | `user_id`, `space_id`, `starts_at`, `ends_at`, `status` (`active` / `cancelled`), `cancelled_at`, `cancel_reason`, `cancelled_by` (`user` / `admin` / `system`), `checked_in_at` |
| `reservation_details` (görünüm) | Rezervasyonun anlık durumunu (`upcoming`, `ongoing`, `completed`, `cancelled`) ve QR için son anı (`check_in_deadline`) hesaplar |

Rezervasyonlar **hiçbir zaman silinmez**. İptal edilen kayıt `status = 'cancelled'`
olarak kalır, böylece kullanıcının geçmişi korunur.

## Çakışma engeli: EXCLUDE kısıtı

```sql
CONSTRAINT no_space_overlap EXCLUDE USING gist (
    space_id                          WITH =,
    tsrange(starts_at, ends_at, '[)') WITH &&
) WHERE (status = 'active')
```

Türkçesi: *"`space_id`'si aynı olan (`=`) iki aktif satırın zaman aralıkları kesişemez (`&&`)."*

- `tsrange(..., '[)')`: başlangıç dahil, bitiş hariç aralık. Bu yüzden 10:00–12:00 ile
  12:00–14:00 **çakışma sayılmaz**, uç uca rezervasyon yapılabilir.
- `WHERE (status = 'active')`: iptal edilen rezervasyonlar kontrole girmez, iptal edilen
  saat tekrar alınabilir.
- `btree_gist` eklentisi: sayı (`space_id`) ile zaman aralığını aynı GiST indeksinde
  karşılaştırabilmek için gerekiyor.

Aynı mantıkla `no_user_overlap` kısıtı da bir öğrencinin aynı saatte iki farklı yerde
rezervasyon tutmasını engelliyor.

### Neden uygulamada kontrol etmek yetmez?

"Önce `SELECT` ile masa boş mu bak, boşsa `INSERT` et" yöntemi tek kullanıcıda çalışır
ama iki kişi aynı anda istek gönderirse ikisi de "boş" sonucunu görür ve ikisi de kaydeder.
Buna **race condition (yarış durumu)** denir. EXCLUDE kısıtı kontrolü indeks üzerinden
atomik yapar, ikinci `INSERT` hata ile reddedilir.

## Diğer kurallar

| Kural | Nerede |
|---|---|
| Bitiş başlangıçtan sonra olmalı | `CHECK chk_order` |
| Tam saatte başlayıp bitmeli (10:00, 11:00…) | `CHECK chk_full_hours` |
| En fazla 4 saat | `CHECK chk_max_duration` |
| 08:00–22:00 arası, aynı gün | `CHECK chk_opening_hours` |
| Geçmiş saate rezervasyon yapılamaz | trigger `reservations_guard` |
| En fazla 14 gün sonrasına | trigger `reservations_guard` |
| Sadece başlamamış rezervasyon iptal edilebilir | trigger `reservations_guard` |
| İptal zamanı otomatik yazılır | trigger `reservations_guard` |
| Rezervasyonun saati / masası sonradan değiştirilemez | trigger `reservations_guard` |
| Kayıt silinemez, sadece iptal edilir | trigger `reservations_guard` |
| QR en erken başlangıçtan 15 dk önce, en geç `check_in_deadline`'a kadar okutulabilir; bir kez | trigger `reservations_guard` |
| Öğrenci sadece başlamamış, yönetici bitmemiş rezervasyonu iptal edebilir | trigger `reservations_guard` |
| Sistem sadece QR okutulmamış ve süresi geçmiş rezervasyonu iptal edebilir | trigger `reservations_guard` |
| Kapalı alana yeni rezervasyon yapılamaz | trigger `reservations_guard` |

`CHECK` kısıtlarının içinde "şu anki zaman" (`now()`) kullanılamadığı için zamana
bağlı kurallar trigger ile yazıldı.

## 15 dakika kuralı (sürüm 2)

```sql
check_in_deadline(starts_at, created_at) = GREATEST(starts_at, created_at) + 15 dakika
```

- Öğrenci masadaki QR'ı okutunca `checked_in_at` yazılır.
- `cancel_no_shows()` fonksiyonu, `check_in_deadline`'ı geçmiş ve QR okutulmamış aktif
  rezervasyonları `cancelled_by = 'system'` ile iptal eder. İptal edilince EXCLUDE kısıtının
  dışında kalır, yani masa hemen başkasına açılır.
- `GREATEST(...)` neden var? 10:40'ta 10:00–12:00 için rezervasyon yapan kişinin süresi
  yapar yapmaz dolmasın; geç yapılan rezervasyonda süre oluşturulma anından sayılır.
- Fonksiyonu kim çağırıyor? Backend, **her API isteğinden önce**. Ekranda görülen bilgi
  her zaman güncel olur ve ayrı bir zamanlayıcı (cron) gerekmez.

## Çalıştırma

Proje klasöründen:
```
python database/init_db.py
python database/cakisma_testi.py
```

Beklenen test çıktısı:
```
1) 10 kullanıcı aynı anda Masa 101 / ... 10:00-12:00 istiyor
   => 1 başarılı, 9 reddedildi  ->  DOĞRU ✔
2) Sınır durumları
   11:00-13:00 (kısmi çakışma)         REDDEDİLDİ ✔
   09:00-10:00 (hemen önce, uç uca)    BAŞARILI   ✔
   12:00-13:00 (hemen sonra, uç uca)   BAŞARILI   ✔
3) İptal edilen saat tekrar rezerve edilebilir mi?   BAŞARILI ✔
```

## Sunumda anlatılacaklar

1. Üç tablo ve aralarındaki ilişki (ER şeması yukarıda).
2. `no_space_overlap` kısıtı satır satır: `=`, `&&`, `[)`, `WHERE status = 'active'`.
3. Race condition nedir, neden uygulama kontrolü yetmez.
4. **Canlı:** `python database/cakisma_testi.py` çalıştır, 1 başarılı / 9 reddedildi sonucunu göster.
5. Trigger ile korunan kurallar ve kayıtların neden silinmediği.
6. Sürüm 2: rol sütunu, QR anahtarı, 15 dk kuralı. **Canlı:** `python database/giris_testi.py`.

## Olası sorular

- **Neden PostgreSQL?** MySQL ve SQLite'ta EXCLUDE kısıtı yok. Aynı işi trigger ve kilitle
  yapmak mümkün ama daha karmaşık ve hataya açık.
- **Neden `TIMESTAMP` (saat dilimsiz)?** Kütüphane tek bir şehirde. Bütün saatler yerel
  saat (Europe/Istanbul) olarak tutuluyor; bağlantı açılırken saat dilimi ayarlanıyor.
- **İptal edilen kayıt neden silinmiyor?** Kullanıcının geçmiş rezervasyonlarını görebilmesi
  isterin bir parçası. Silseydik geçmiş kaybolurdu.
- **Test çıktısında neden bazen "deadlock sonrası tekrar denendi" yazıyor?** Eşzamanlı
  iki INSERT, EXCLUDE kontrolü sırasında birbirini bekleyebilir; PostgreSQL birini iptal
  eder. Bu bir hata değil, kısıtın bilinen bir davranışı. Tekrar denemede normal çakışma
  hatası gelir. Önemli olan sonuç değişmiyor: her zaman tam 1 kayıt kabul ediliyor.
  Test 50 kez çalıştırıldı, 50'si de geçti (18'inde deadlock + tekrar deneme oldu).
- **QR'a neden masa id'si değil de `qr_token` yazılıyor?** `?masa=3` olsaydı biri evden
  adresi tahmin edip "geldim" diyebilirdi. 32 haneli rastgele anahtar tahmin edilemez.
- **Neden `status = 'no_show'` diye yeni durum yok?** Gelinmeyen rezervasyon da bir iptal;
  `cancelled_by = 'system'` kimin iptal ettiğini söylüyor. Böylece EXCLUDE kısıtı ve
  görünüm değişmeden kaldı.
- **Test geçmiş saate nasıl rezervasyon ekliyor?** `giris_testi.py` trigger'ı kendi
  transaction'ı içinde geçici olarak devre dışı bırakır ve sonunda her şeyi geri alır (rollback).
- **Performans?** EXCLUDE kısıtı otomatik olarak bir GiST indeksi oluşturur. Kontrol tüm
  tabloyu taramaz, indeks üzerinden yapılır.
