# Parkur Yarışı

Fizik tabanlı 3D engelli parkur koşu yarışı. **Godot 4.8 + Jolt Physics**, GDScript.

## Tarayıcıda oyna

**https://egesudo.github.io/parkur-yarisi-3d/** — kurulum gerekmez (masaüstü Chrome / Edge / Firefox, WebGL 2).
İlk tıklama fareyi kilitler ve sesi açar; Esc kilidi bırakır ve yarışı duraklatır. Grafik kalitesi
Esc menüsünden ya da F4 ile değişir (tarayıcıda Orta ile başlar).

Web derlemesi Godot'nun Compatibility (WebGL 2) renderer'ını kullanır: SSAO, SSIL, SDFGI, hacimsel
sis ve TAA orada yoktur; gölge, MSAA, glow ve kalabalık yoğunluğu kalite seviyesine göre ölçeklenir.

**Yayın otomatik:** `main` dalına her gönderimde `.github/workflows/web.yml` web sürümünü
derleyip GitHub Pages'e koyar (Actions sekmesinden elle de başlatılabilir).

**Yerelde derlemek:** Godot 4.8 dışa aktarma şablonları gerekir (Editor → Manage Export
Templates). Ardından:
```
godot --headless --path . --export-release "Web" build/web/index.html
```
Derleme tek iş parçacıklıdır, bu yüzden özel sunucu başlığı (COOP/COEP) gerekmez.

## Çalıştırma

- **Editörle:** Godot'yu aç → *İçe Aktar* → bu klasördeki `project.godot` → **F5** (yarış sahnesi açılır; `scenes/levels/test_level.tscn` fizik deneme alanıdır).
- **Komut satırından:**
  ```
  godot --path <proje klasörü>
  ```
  (`godot` komutu yeni açılan bir terminalde tanınır; tanınmazsa tam yol:
  `%LOCALAPPDATA%\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_*\Godot_v4.8-stable_win64.exe`)

## Kontroller

| Tuş | Eylem |
|---|---|
| WASD / ok tuşları | Koş (kameraya göre) |
| Shift | Sprint |
| Space | Zıpla (coyote time + jump buffer; basılı tutarsan daha yüksek zıplar) |
| Ctrl / C | Kay (hızın 4 m/s'nin üstündeyken) |
| Fare | Kamera |
| R | Yeniden doğ |
| Esc | Fareyi serbest bırak (tıklayınca tekrar yakalar) |
| F3 | Fizik hata ayıklama paneli |

Oyun kolu da desteklenir (sol çubuk, A zıpla, B kay, sağ çubuk kamera).

## Testler

```
powershell -ExecutionPolicy Bypass -File run_tests.ps1          # fizik birim testleri
powershell -ExecutionPolicy Bypass -File run_tests.ps1 -Race    # + 4 yapay zekâ ile uçtan uca yarış
```
Fizik testleri ekransız çalışır: ivmelenme, sürtünmeye göre durma mesafesi (buz ve normal zemin), zıplama
yüksekliği, coyote time, jump buffer, kayarak alçak bariyerin altından geçme, darbeyle sendeleme ve sandık itme.
Yarış testi dört koşucuyu da yapay zekâyla sürer; hepsi bitirmezse başarısız sayılır.

Görsel duman testleri (pencere açar, ekran görüntüsü kaydeder):
```
godot --path . -s res://tests/capture_race.gd -- <çıktı klasörü>     # yarışın her bölümü + podyum
godot --path . -s res://tests/capture_screens.gd -- <çıktı klasörü>  # test sahnesi
```

## Parkur

Başlangıç → **Dönen kollar** (motor torkuyla döner; alçak kolun üstünden zıpla, yüksek kolun altından kay) →
**Sarkaç köprüsü** (dar, korkuluksuz; menteşeli çekiçler) → **Barikatlar** (devrilir, 5 sn sonra kendini kurar) →
**Buz yokuşu** (μ=0.06, kayan sandıklar) → **Hareketli platformlar** (boşluk üstünde) →
**Hız pedleri + itici rampa** (8 m boşluğun üstünden atla) → **Finiş** → podyum adası.
Her bölüm başında kontrol noktası vardır; düşen koşucu orada yeniden doğar.

## Grafik kalitesi (F4)

| | Gölge | Kenar yumuşatma | SSAO | SSIL | Glow | Hacimsel sis | SDFGI |
|---|---|---|---|---|---|---|---|
| Düşük | 2048 | FXAA + FSR %77 | – | – | – | – | – |
| Orta | 4096 | MSAA 2x | ✓ | – | ✓ | – | – |
| Yüksek (varsayılan) | 4096 | MSAA 4x | ✓ | ✓ | ✓ | – | – |
| Ultra | 8192 | MSAA 4x + TAA | ✓ | ✓ | ✓ | ✓ | ✓ |

## Mimari

```
scripts/
  core/asset_library.gd     modeller id ile yüklenir (asset_registry.json → kendi modelin → yedek model)
  core/game_input.gd        giriş eylemleri (autoload)
  runner/runner_body.gd     RigidBody3D tabanlı koşucu: kuvvet/sürtünme/momentum, zıplama, kayma, darbe
  runner/runner_visual.gd   modeli yükler, harekete göre döndürür, AnimationTree ile animasyonları karıştırır
  runner/player_controller.gd  klavye/oyun kolu → koşucu (AI kontrolcüsü aynı arayüzü kullanır)
  camera/follow_camera.gd   yumuşak takip, hıza göre FOV, darbede sarsıntı
  world/static_prop.gd      editörde görünen sabit parça; çarpışma modelin kendi mesh'inden üretilir
  world/dynamic_prop.gd     itilebilir fizik nesnesi
  world/surface_library.gd  zemin türleri (gerçek PhysicsMaterial sürtünmesi)
  obstacles/                spinner (motor torku), pendulum (HingeJoint3D), barricade, moving_platform, boost_area
  race/course.gd            parkuru modüler parçalardan kurar (editörde de görünür), kontrol noktaları, AI yol noktaları
  race/race_manager.gd      geri sayım, sıralama, bitiş süreleri, podyum
  runner/ai_controller.gd   ışın izlemeli yapay zekâ (zıpla / kay / bekle / etrafından dolan / boşlukta zamanlama)
  ui/race_hud.gd            sıralama, ilerleme çubuğu, süre, geri sayım, sonuç tablosu
  core/graphics_settings.gd kalite ön ayarları (autoload "Graphics")
  core/layers.gd            çarpışma katmanları: world / runner / obstacle / trigger
tools/blender/generate_models.py   yedek .glb modelleri üretir
assets/models/README.md            model ekleme rehberi
```

**Fizik modeli:** Koşucunun hızı hiçbir zaman doğrudan atanmaz. Bacakların istediği ivme hesaplanır ve
zeminin taşıyabileceği değerle sınırlanır: `a_max = min(bacak gücü, μ_zemin · g · cosθ)` (Coulomb sürtünmesi).
Yerçekimi, hava direnci (v²) ve bütün çarpışma itkileri Jolt'tan gelir. Darbeler, kontrolcünün yol açmadığı
hız değişiminden algılanır; eşik aşılırsa koşucu sendeler ve savrulur.
