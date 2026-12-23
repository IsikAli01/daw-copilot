# DAW Copilot (v0, Reaper)

DAW'dan bağımsız bir yapay zeka asistanı. Model yalnızca ortak formatı (`dawcopilot/v0`) görür; her DAW için ince bir adaptör bu formatı okur ve aksiyonları uygular. İlk adaptör REAPER (ReaScript, Lua).

## REAPER içindeki asistan
`reaper/DawCopilot_Assistant.lua`, REAPER'ın içinde bir sohbet paneli açar. Açık projeyi canlı izler; her soruda projenin o anki halini ve son yaptığın işlemleri Claude'a gönderir, cevabı yazıldıkça gösterir.

**Kurulum**
1. [platform.claude.com](https://platform.claude.com) üzerinde bir API anahtarı oluştur ve hesaba kredi yükle. Bu, claude.ai aboneliğinden ayrı ücretlendirilir.
2. REAPER'da Actions > Show action list > New action > Load ReaScript ile `reaper/DawCopilot_Assistant.lua` dosyasını seç ve çalıştır.
3. İlk soruda açılan pencerede kutuya tıkla ve anahtarı yapıştır.

**Neler yapabilir**
- REAPER'ın işleyişi ve projendeki sorunlar hakkında soruları cevaplar (routing, FX, kayıt, otomasyon, render...).
- Action adlarını ve kısayolları senin REAPER kurulumunda arar.
- Track'lerin FX parametrelerini ve MIDI notalarını okur.
- Sen isteyince projeyi değiştirir. Her değişiklik tek bir undo adımıdır.
- Sesi duyamaz; yalnızca ayarları ve meter tepe değerlerini görür.

**Bilmen gerekenler**
- Soru sorduğunda proje, track, FX ve marker adları, ayarlar ve gerekirse MIDI notaları Claude API'sine gider. Ses dosyaları gönderilmez. Gönderilen veriler için Anthropic'in API saklama politikası geçerlidir.
- Anahtar bu repoda değil, REAPER resource klasöründeki `DawCopilot/auth.conf` dosyasında düz metin olarak durur. Kimseyle paylaşma.
- Model ve düşünme seviyesi `reaper/dc_claude.lua` dosyasının başındaki `MODEL` ve `EFFORT` ile değişir. Varsayılan `claude-haiku-5-5` hızlı ve ucuzdur. `claude-opus-5-6` daha iyi cevap verir ama yaklaşık 40 kat pahalıdır ve veriler 30 gün saklanır.
- Windows 10+ ve macOS ile gelen `curl` kullanılır; Python gerekmez.

## Klasörler
- `reaper/` REAPER adaptörü
  - `DawCopilot_Assistant.lua` sohbet paneli. `dc_chat.lua` sohbet mantığı, `dc_claude.lua` Claude API bağlantısı.
  - `DawCopilot_Export.lua` açık projeyi `project_state.json` olarak dışa aktarır (track, volume/pan, FX, MIDI notalar; konumlar quarter note cinsinden).
  - `DawCopilot_Apply.lua` `actions.json` içindeki aksiyonları uygular. Hepsi tek bir undo adımıdır (Ctrl+Z hepsini geri alır).
  - `dc_project.lua` projeyi okuyan ve değiştiren ortak kod, `dc_json.lua` JSON okuyucu/yazıcı.
- `python/` model tarafı
  - `dawcopilot/theory.py` akor ve progresyonları aksiyonlara çevirir.
  - `dawcopilot/tokens.py` dışa aktarılan projeyi ML eğitimi için REMI tarzı token'lara çevirir.
  - `make_chords.py`, `tokenize_project.py` komut satırı örnekleri.

## Export / Apply testi
1. Repoyu bilgisayarına indir (dosyaları başka yere kopyalaman gerekmez):
   ```
   git clone https://github.com/IsikAli01/daw-copilot.git
   ```
2. REAPER'da Actions > Show action list > New action > Load ReaScript ile bu klasördeki `reaper/DawCopilot_Export.lua` ve `reaper/DawCopilot_Apply.lua` dosyalarını seç.
3. (Opsiyonel) Kendi akor progresyonunu üret. Repoda hazır bir örnek `actions.json` var, ilk testte bu adımı atlayabilirsin:
   ```
   python python/make_chords.py Dm7 G7 Cmaj7 Am7
   ```
   Bu, `reaper/actions.json` dosyasını yazar.
4. REAPER'da `DawCopilot_Apply` aksiyonunu çalıştır. ReaSynth'li yeni bir "Copilot Chords" track'i ve 4 akorluk bir MIDI klip oluşmalı.
5. `DawCopilot_Export`'u çalıştır, sonra token'lara bak:
   ```
   python python/tokenize_project.py reaper/project_state.json
   ```

## Aksiyonlar (v0)
`track` alanı 0 tabanlı index ya da track adı olabilir. MIDI nota konumları klibin başına göredir.

| type | alanlar |
|---|---|
| `create_track` | `name`, `index` (opsiyonel) |
| `create_midi_clip` | `track`, `start_qn`, `length_qn`, `name`, `notes[]` (`pitch`, `velocity`, `start_qn`, `length_qn`, `channel`) |
| `set_volume` | `track`, `volume_db` |
| `set_pan` | `track`, `pan` (-1..1) |
| `set_mute` | `track`, `mute` |
| `set_tempo` | `bpm` |
| `add_fx` | `track`, `fx_name` (ör. `ReaEQ`, `ReaComp`, `ReaSynth`) |

## Sonraki adımlar
- Aksiyon logu: kullanıcının izniyle yapılan işlemleri kaydedip "sıradaki adım" modeli için veri toplamak.
- Kendi projelerinden token verisi toplayıp küçük bir transformer'ı eğitmek.
- Aynı asistanı başka DAW'lara taşımak: yalnızca `dc_project.lua`'nın karşılığı yeniden yazılır.
