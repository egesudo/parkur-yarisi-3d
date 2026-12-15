# 3D modeller: nereye, hangi formatta?

Oyundaki her görsel `assets/asset_registry.json` içinde bir **kimlik (id)** ile tanımlıdır.
Her kaydın iki yolu vardır:

| Alan | Anlamı |
|---|---|
| `path` | **Senin modelin.** Dosya varsa bu kullanılır. |
| `fallback` | Blender betiğiyle üretilmiş yedek model (`generated/`). `path` boşsa veya dosya yoksa kullanılır. |
| `scale`, `offset`, `rotation_y` | Yanlış boyut, pivot veya yönle gelen modelleri düzeltmek için. |
| `animations` | (Karakterler) oyundaki durum → modeldeki klip adı eşlemesi (Idle, Run, Sprint, Jump, Fall, Slide, Stumble). |
| `target_height` | (Karakterler) model bu boya (m) ölçeklenir ve ayakları otomatik olarak `y = 0`'a oturtulur. Varsayılan 1,8. |

Bir model eksikse oyun çökmez: yedek model ya da boş bir düğüm kullanılır ve konsola uyarı yazılır.

## Klasörler

```
assets/models/
  characters/    koşucu karakterler (animasyonlu, rigged)
  obstacles/     dinamik engeller (sandık, varil, barikat ...)
  environment/   zemin, rampa, duvar, dekor
  generated/     Blender betiğinin ürettiği yedekler (elle düzenleme, yeniden üretilir)
```

## Format kuralları

- **Tercih edilen: `.glb`** (tek dosya, dokular gömülü). `.gltf` + dokular da çalışır. Güvenlik gereği **yalnızca `.glb` / `.gltf`** yüklenir ve yol `res://` ya da `user://` altında olmalıdır; FBX dosyalarını Blender ile `.glb` olarak dışa aktar.
- 1 birim = 1 metre. Karakter yaklaşık **1,7–1,8 m** boyunda olmalı.
- Karakterlerde ayaklar `y = 0`'da olmalı ve model **+Z yönüne** bakmalı. Bakmıyorsa `rotation_y: 180` ver.
- Dosyayı klasöre attıktan sonra editörü açman yeterli; Godot dosyayı kendisi içe aktarır.
  Editör kapalıyken eklenen `.glb` dosyaları da oyun açılışında doğrudan okunur.

## Önerilen ücretsiz kaynaklar (CC0 / ücretsiz)

| Ne için | Kaynak | Format | Not |
|---|---|---|---|
| Karakter + animasyonlar | **Quaternius – Universal Animation Library** ve **Ultimate Animated Character Pack** (quaternius.com / itch.io) | glTF / FBX | CC0. Idle, Run, Jump vb. klipler hazır gelir |
| Sendeleme / darbe animasyonu | **Mixamo** (mixamo.com, ücretsiz Adobe hesabı) | FBX | "Stumble Backwards", "Hit Reaction", "Running Slide" gibi klipler. *Without Skin* olarak indirip karaktere ekleyebilirsin |
| Zemin, rampa, dekor | **Kenney – Platformer Kit** (kenney.nl/assets/platformer-kit) | GLB / FBX | CC0. Zip içindeki `Models/GLB format` klasörünü kullan |
| Engeller | **Kenney – Mini Arena / Prototype Kit**, Quaternius **Ultimate Platformer Pack** | GLB | CC0 |

## İnsan iskeleti (humanoid)

Hazır atletlerin iskeleti Godot'nun **SkeletonProfileHumanoid** adlarını kullanır:
`Root > Hips > Spine > Chest > Neck > Head`, `Chest > Left/RightUpperArm > LowerArm > Hand`,
`Hips > Left/RightUpperLeg > LowerLeg > Foot > Toes`. Karakter **+Z**'ye bakar, solu **+X**'tedir.

Kendi modelin (ör. Mixamo'dan) farklı kemik adları kullanıyorsa iki yol var:
1. **Kendi klipleriyle:** modelin içindeki klip adlarını `animations` eşlemesine yaz (ör. `"run": "mixamo.com|Running"`). Bu yeterlidir.
2. **Bizim kliplerimizle:** Godot editöründe modeli seç → *Import* sekmesi → *Skeleton3D* → *Retarget* → *Bone Map* →
   *SkeletonProfileHumanoid*, sonra *Reimport*. Kemikler standart adlara çevrilir; animasyonlar ortak kullanılabilir.

Hazır atletler `tools/blender/models_athlete.py` ile üretilir (yaklaşık 12–13 bin üçgen, 20 kemik, renk bölgesi başına
1 malzeme). Görünüşü değiştirmek için dosyanın sonundaki `VARIANTS` sözlüğünü düzenleyip şunu çalıştır:
```
blender -b --factory-startup -P tools/blender/generate_models.py -- assets/models/generated only=runner_
```
Kontrol görüntüsü (önden/yandan/arkadan, pozlar, dört atlet):
```
godot --path . -s res://tests/capture_character.gd -- <çıktı klasörü>
```

## Örnek: kendi karakterini bağlamak

1. `MyRunner.glb` dosyasını `assets/models/characters/` içine `runner_player.glb` adıyla kopyala.
2. `asset_registry.json` içinde `runner_player` kaydının `path` alanı zaten bu dosyayı gösteriyor.
   Farklı bir ad kullandıysan bu alanı güncelle.
3. Model çok büyük veya küçük görünüyorsa `scale` değerini, ters bakıyorsa `rotation_y: 180` değerini ayarla.
4. Animasyon klip adları farklıysa `animations` eşlemesini düzelt
   (ör. `"run": "Running_A"`). Bu eşleme Adım 3'te bağlanacak.

## Yedek modelleri yeniden üretmek

```
"C:\Program Files\Blender Foundation\Blender 5.3\blender.exe" -b --factory-startup -P tools/blender/generate_models.py -- assets/models/generated
```
