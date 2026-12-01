# Audyt Flotaryx — Etap 0

Punkt odniesienia z 1 grudnia 2026 to `main` w commicie `49c6c0a2c05e23a2ff784b7a13c54bdc4fccff35` (533 śledzone pliki). Odczytano `01_PRZEKAZANIE.md` z pakietu `Flotaryx_przekazanie_2026-11-29.zip`, indeks bieżącego repozytorium i punkty wejścia wszystkich jego warstw. Pakiet wskazywał starszy kod i pilotaż UK, więc o stanie bieżącym rozstrzyga nowszy commit i dowody jego wdrożenia. Audyt odróżnia obecność kodu, pokrycie testami oraz faktyczny odbiór hostowanej usługi.

| Obszar | Działa lub ma dowód | Szkic, błędy i braki |
| --- | --- | --- |
| Fleet | CRUD pojazdów, kierowców i przypisań, kontrole, usterki, dokumenty, naprawy, CSV i przypomnienia mają kod. Kompatybilność ról kierowcy sprawdzają testy SQL i testy połączone. Tryb trial nowych firm ma migrację ustawiającą 7 dni. | Brak wspólnego rejestru rynków. Brak dowodu pełnej obsługi roli księgowego, offline ze zdjęciami i synchronizacją oraz kompletnego Fleet Health Score, audytu flot, TCO i wielu oddziałów. Nie uznajemy przypomnień operacyjnych za walidację prawną. |
| Fleet ↔ Garage | Istnieją przekazanie usterki, akceptacja wersji wyceny i statusy z historią. Poprzedni odbiór QA potwierdził syntetyczne zlecenie do odbioru. | Brak pełnej macierzy rynków i dowodu ścieżki z wybranym warsztatem bez konta. |
| Garage | Profile warsztatów, role właściciela, doradcy i mechanika, zlecenia, stanowiska, wyceny i zdjęcia mają kod oraz testy w izolowanym Supabase. | Brak pełnej macierzy abonamentu Garage dla rynków. Produkcja nie ma udokumentowanego odbioru trzech progów oraz faktur krajowych. |
| Booking | PR #270 dodał katalog we Flotaryx. PR #271 rozszerzył formularz o wyszukiwanie lokalnych warsztatów poprzez jawny link Map Google. Produkcyjna próba dla Warszawy otworzyła wyniki. QA dowiódł potwierdzenia zgłoszenia i historii klienta. | Wewnętrzne wyszukiwanie po kodach i dodawanie adresów mają jeszcze ograniczenia zapisane w SQL katalogu. Wyniki zewnętrzne są w Mapach Google. Brak odbioru ocen po zleceniu i pełnej ścieżki wewnątrz Flotaryx we wszystkich rynkach. |
| Płatności | Kod zakupów, zarządzania i podpisanego webhooka Sandbox istnieje. QA ma 18 aktywnych cen testowych. Jest dowód GBP pierwszego zakupu i nieudanego odnowienia z odzyskaniem dostępu. | Waluty oferty, tworzenia firmy i Checkout nie mają identycznego zakresu. Konfiguracja metod w Dashboard Stripe i pełna matryca cen/VAT per rynek wymagają osobnego dowodu. Szczegóły w [PLATNOSCI.md](PLATNOSCI.md). |
| Język i marketing | Selektor web i Flutter podają 12 języków. Istnieją słowniki, testy wąskich widoków Garage i rozdzielone dokumenty prawne. | Nadal są ciągi wpisane na stałe w kodzie. Brak jednego dowodu kompletności wszystkich powierzchni, profesjonalnej korekty wszystkich dokumentów, pseudolokalizacji, pełnego RTL i gotowych bramek SEO per rynek. |
| Środowiska i bezpieczeństwo | Publiczna witryna ma ręczną bramkę Pages. QA ma prywatny frontend i osobny Supabase. Istnieją testy RLS, browser E2E i procedura odtworzenia izolowanej bazy. | Odczyt rejestrów dał 44 migracje w QA i 34 w produkcji. Repozytorium nie wystarcza do odtworzenia dokładnej hostowanej bazy, Auth, Storage i sekretów. `001_fleetpilot.sql` wykonuje reset. Obecny CI tworzy własne, jawnie ograniczone środowisko testowe. Brak zbiorczej bramki per rynek. |

Dowody zdalne. [Wdrożenie strony](https://github.com/jdrynko-hue/FleetPilot/actions/runs/46751906124) · [Regresja PR #271](https://github.com/jdrynko-hue/FleetPilot/actions/runs/46749959475) · [Odzyskanie dostępu po zapłacie tej samej faktury w QA](https://github.com/jdrynko-hue/FleetPilot/actions/runs/46521691704).

## Plan Etapu 0 i odbiór

1. Zamrozić opis płatności oraz zakres 12 rynków na podstawie selektorów i aktualnego kodu.
2. Przygotować wspólne dane rynkowe, odczyt dla Flutter oraz migrację addytywną z RLS i bramką statusu live.
3. Wydzielić jedną komendę odtwarzającą izolowany zestaw Fleet, Garage, Booking i rynków z jednoznaczną kolejnością. Dodać syntetyczne zestawy dla wszystkich 12 rynków i powtarzalne sprawdzenie w CI.
4. Zweryfikować i zastosować wyłącznie nowy rejestr oraz dane demonstracyjne konfiguracji w prywatnym Supabase QA. Sprawdzić liczbę krajów, statusy i kontrolę dostępu. Staging aplikacji i pełny odbiór funkcji pozostają zgodnie z kolejnością w Etapie 8.
