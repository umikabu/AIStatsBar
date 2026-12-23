# AIStatsBar — Periyodik Otomatik Bakım & Güncelleme Promptu

Bu dosya, **AIStatsBar** uygulamasındaki parametrik model listesi, context window / auto-compact sınırları, API token fiyatları (`$/1M`), sağlayıcı preset/endpoint'leri ve Service Status feed URL'lerini periyodik olarak (15 günde 1 veya ayda 1) güncelleyip canlıya almak için hazırlanmış **kopyala-yapıştır AI promptunu** içerir.

## Çalışma Mantığı

1. AI agent, resmi sağlayıcı dokümantasyonlarını ve status sayfalarını web'de doğrular.
2. Yalnızca **`Sources/AIStatsBarCore/Resources/catalog.json`** dosyasını günceller (`schemaVersion: 1` korunur).
3. `python3 Scripts/validate-catalog.py --check-urls` ve `swift test` kapılarından geçirir.
4. Değişiklik varsa **`./Scripts/publish-catalog-update.sh --mode catalog-only`** ile commit edip `origin main`'e pushlar:
   - Mevcut kullanıcıların uygulamaları en geç **15 gün içinde** (veya *Settings → Updates & Catalog → Refresh* ile anında) yeni kataloğu canlı olarak alır; yeniden derleme gerekmez.
   - Yeni bir `.dmg` / Homebrew sürümü de kesilmek istenirse `--mode release` kullanılır (patch tag `v1.0.x` basar, GitHub Actions release + Homebrew Cask otomatik güncellenir).

---

## Kopyala-Yapıştır Prompt (Her 15 Günde 1 veya Ayda 1 Çalıştırın)

```text
AIStatsBar deposunda periyodik parametrik katalog güncellemesini çalıştır ve canlıya al.

Kurallar ve Adımlar:
1. Resmi sağlayıcı dokümantasyonlarını ve fiyatlandırma/status sayfalarını web aramasıyla kontrol et (yalnızca birincil/resmi kaynaklara güven; doğrulanmamış blog/söylenti verisi ekleme):
   - Model listesi, context window limitleri ve API token fiyatları ($/1M input, output, cacheRead, cacheWrite):
     * Anthropic (Claude Opus / Sonnet / Haiku / Fable / Mythos) + Claude Code 1M auto-compact kalibrasyonları
     * OpenAI / Codex (GPT-5 / GPT-6 / Codex / o-serisi)
     * Google Gemini & Antigravity (Gemini Pro / Flash / Flash-Lite / Gemini 4 serisi)
     * DeepSeek, Moonshot / Kimi, Z.AI / GLM
   - Sağlayıcı API preset endpoint'leri ve Service Status feed URL'leri (OpenAI/Codex, Anthropic/Claude, Google Cloud/Gemini/Antigravity, Z.AI, Moonshot/Kimi, DeepSeek, OpenRouter, Copilot, Cursor, Windsurf, Mistral, Perplexity, xAI/Grok, Groq).
2. Sadece `Sources/AIStatsBarCore/Resources/catalog.json` dosyasını (`Catalog/catalog.schema.json` şemasına uygun şekilde) güncelle:
   - `schemaVersion` değerini `1` olarak koru, `refreshIntervalDays` değerini `15` bırak.
   - `catalogVersion` değerini bugünün tarihine göre `YYYY.MM.DD.N` formatında artır (aynı günde birden fazla güncelleme varsa `.N` son ekini artır).
   - `updatedAt` alanını güncel UTC ISO-8601 (`Z`) zamanına çek ve `notes` alanına kısa değişiklik özeti yaz.
   - Eski/emekli modelleri SİLME (kullanıcıların son 30 günlük/geçmiş maliyet logları ve conversation kayıtları hâlâ bu model adlarını kullanır); yeni modelleri en spesifik `matchPatterns` üstte olacak şekilde ekle, değişen fiyatları güncelle.
   - Tüm URL'lerin kimlik bilgisi içermeyen katı `https://` URL'leri olduğundan emin ol.
3. Doğrulama kapılarını çalıştır:
   - `python3 Scripts/validate-catalog.py --check-urls` (hata kodu 0 olmalı; kırık/değişmiş URL uyarısı varsa resmi yeni URL'yi araştırıp düzelt)
   - `swift test` (tüm testler 0 hata ile geçmeli)
4. Eğer `Sources/AIStatsBarCore/Resources/catalog.json` dosyasında anlamlı bir değişiklik oluştuysa canlıya al:
   - Varsayılan olarak katalog OTA yayını için `./Scripts/publish-catalog-update.sh --mode catalog-only` çalıştır (yeni binary release gerekiyorsa kullanıcı onaylı `--mode release` kullan).
   - Değişiklik yoksa boş commit atma ve "Katalog güncel, değişiklik yok" şeklinde raporla.
5. Sonuçta Türkçe, kısa bir özet tablo ver: güncellenen/eklenen modeller, değişen fiyat/limit/URL kalemleri, doğrulama çıktıları ve canlı yayın (`commit` / `push`) durumu.
```

## Zamanlama İpucu

- Antigravity içinde tekrarlı bir görev olarak kurmak için `/schedule` komutunu kullanıp yukarıdaki promptu **15 günde bir** veya **ayda bir** (`0 10 1,15 * *` veya `0 10 1 * *`) çalışacak şekilde bağlayabilirsiniz.
- Yeni bir UI/kod özelliği eklenmediği sürece `--mode catalog-only` yeterlidir; yeni bir ikili (`.dmg` / Homebrew) sürümü kesmek istediğinizde komutu `--mode release` ile çalıştırmanız yeterlidir.
