# DAW Copilot (v0, Reaper)

DAW'dan bağımsız bir yapay zeka asistanı. Model yalnızca ortak formatı (`dawcopilot/v0`) görür; her DAW için ince bir adaptör bu formatı okur ve aksiyonları uygular. İlk adaptör REAPER (ReaScript, Lua).

## Klasörler
- `reaper/` REAPER adaptörü
  - `DawCopilot_Export.lua` açık projeyi `project_state.json` olarak dışa aktarır (track, volume/pan, FX, MIDI notalar; konumlar quarter note cinsinden).
  - `DawCopilot_Apply.lua` `actions.json` içindeki aksiyonları uygular. Hepsi tek bir undo adımıdır (Ctrl+Z hepsini geri alır).
  - `dc_json.lua` bağımlılıksız JSON okuyucu/yazıcı.
- `python/` model tarafı
  - `dawcopilot/theory.py` akor ve progresyonları aksiyonlara çevirir.
  - `dawcopilot/tokens.py` dışa aktarılan projeyi ML eğitimi için REMI tarzı token'lara çevirir.
  - `make_chords.py`, `tokenize_project.py` komut satırı örnekleri.

## REAPER'da ilk test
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
- Canlı köprü: dosya yerine REAPER içinde arka planda çalışan bir script (`reaper.defer`) ile Python arasında anlık iletişim.
- Aksiyon logu: kullanıcının yaptığı işlemleri kaydedip "sıradaki adım" modeli için veri toplamak.
- Kendi projelerinden token verisi toplayıp küçük bir transformer'ı eğitmek; doğal dil komutlarını bir LLM ile aksiyonlara çevirmek.
