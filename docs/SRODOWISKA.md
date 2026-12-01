# Środowiska i odtworzenie Etapu 0

| Środowisko | Przeznaczenie i granice |
| --- | --- |
| Lokalne | Świeża, niepołączona instancja Supabase na Dockerze. Stos Auth, PostgREST i Storage do testów z syntetyką. Wyłączone potwierdzanie e-maila w lokalnym Auth. |
| Staging | Prywatny Supabase QA `fyestmquqvkdebxxbcky` i istniejący prywatny podgląd. [Podgląd QA](https://flotaryx-qa-preview.jakub-drynko.chatgpt.site/) |
| Produkcja | `flotaryx.com` i Supabase `wqhymmtiawfwjikdaujo`. Ręczne wdrożenie Pages z zatwierdzonego main. Bez nowych migracji Etapu 0. [Procedura produkcji](production-release-runbook.md) |

## Jedna komenda

Wymagania dla uruchomienia całej bazy to Python 3.12, Supabase CLI 2.120.0 i uruchomiony Docker. Pracując w repo, uruchom:

```bash
python3 -B tools/local_stage0.py
```

Polecenie przygotowuje 31 jawnie uporządkowanych migracji w prywatnym katalogu tymczasowym, inicjalizuje nowy projekt i uruchamia lokalny stack. Wyświetla ścieżkę i URL bez kluczy. Nie używa istniejącego katalogu, połączonego projektu, dumpa produkcji ani sekretów z chmury. Do samej reprodukcji plików i ich kolejności bez Dockera użyj:

```bash
python3 -B tools/local_stage0.py --prepare-only
```

Powtórne uruchomienie wymaga zwolnienia lokalnych portów Supabase. Z katalogu nowego projektu można wykonać `supabase stop --no-backup`. Lokalny historyczny reset Fleet jest świadomie ograniczony do jednorazowego replay. Skrypt nie jest procedurą odtworzenia produkcji. Lokalna lista jest w `supabase/local/stage0-migrations.tsv`, z własną numeracją dla izolowanego replay. Zmiany hostowane otrzymują ID w rejestrze właściwego projektu.

Workflow `.github/workflows/market-stage0.yml` uruchamia tę samą komendę, sprawdza uprawnienia i trial oraz publikuje artefakt `market-stage0-matrix`. Zwykłe testy Flutter i Edge są w `full-regression.yml`. Testy matrycy dotyczą konfiguracji i danych demonstracyjnych, a nie pełnych płatności kraju.

## Staging i zatwierdzanie

W prywatnym QA migracja `20261201220348_flotaryx_stage0_market_foundation` połączyła niezmienione treści `supabase/market_staging/markets.sql` i `demo.sql` w jedną transakcję. Odczyt potwierdził 12 rynków staging, 12 syntetycznych zestawów i 0 rynków live. Anonim nie czyta katalogu, rola authenticated może czytać tylko konfigurację i nie ma uprawnień do zmiany ani do prywatnych scenariuszy demo. Produkcyjny odczyt potwierdził brak obu obiektów.

Każdy z 12 zestawów zawiera trzy przykładowe pojazdy Fleet i terminy, wycenę Garage w minor units oraz zgłoszenie Booking z lokalizacją i strefą. To prywatne dane testowe rejestru, bez logowalnych kont, transakcji lub wiadomości. Pełny staging aplikacji, tworzenie kont per rynek i scenariusze użytkowników podlegają kolejnym etapom. Zasady kosztów i metod pozostają w [PLATNOSCI.md](PLATNOSCI.md).
