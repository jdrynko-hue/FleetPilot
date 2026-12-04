# Flotaryx — raport końcowy 2026-12-04

## 1. Podsumowanie

Aktualizacja draftu #300 z **4 grudnia 2026**. Zawężona próba Z2 przeszła na lokalnie odtworzonym schemacie produkcji. Zapisano porównanie trzech kluczy obcych firm, automatyczne otwarcie Subskrypcji po powrocie oraz uzgodnione liczby inwentaryzacji. Produkcja i QA służyły wyłącznie do odczytu katalogu. [Draft #300](https://github.com/jdrynko-hue/FleetPilot/pull/300)

## 2. Zadania

| Zadanie | Status | Dowód | Uwagi |
|---|---|---|---|
| Z1 Ekran zakupu | ZROBIONE I PRZETESTOWANE | [CI powrotu z Checkout](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47421505511) | Sukces Checkout otwiera Subskrypcję właściciela. Testy obejmują także wybór warsztatu, anulowanie i doradcę. |
| Z2 Próba na schemacie produkcji | ZROBIONE I PRZETESTOWANE | [Wyniki](#z2-próba-migracji-na-schemacie-produkcji) | 3/3 migracje, 2/2 wskazane skrypty SQL i worker w trybie `test` zaliczone. Trzy FK udokumentowano w odczycie. |
| Z3 Rekordy past_due sprzed migracji | ZROBIONE I PRZETESTOWANE | [Asercje SQL](../tests/garage_billing_grace.sql) | Oba przypadki sprawdzone na syntetycznej bazie PostgreSQL 17.5. |
| Z4 Zrzuty ekranu | ZROBIONE I PRZETESTOWANE | [Artefakt GitHub Actions](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320) | 42/42 scenariusze. Artefakt wygasa 11 grudnia 2026. |
| Z5 Macierz rynków | ZROBIONE I PRZETESTOWANE | [Macierz](MARKET_MATRIX_DRAFT.md) | 87 wierszy dla 29 krajów i trzech modułów. 23 mapowania płatności zgodne między UI, funkcją Checkout i SQL Garage. |
| Z6 Inwentaryzacja tłumaczeń | ZROBIONE I PRZETESTOWANE | [Inwentaryzacja](I18N_INVENTORY.md) | 156 dopasowań skanu i 166 ręcznie zweryfikowanych wystąpień w pięciu plikach. 161 różnych tekstów EN. |
| Z7 Plan wdrożenia | ZROBIONE I PRZETESTOWANE | [Plan](PLAN_WDROZENIA_PRODUKCJA.md) | Zweryfikowane bloki SQL do odczytu w bazie jednorazowej. |

## 3. Błędy i odstępstwa

Pierwszy Flutter CI zgłosił `Found 0 widgets with key [garage_billing_trial]`. Lista była wirtualizowana, a test przy 320 px oczekiwał wyrenderowania stopki bez przewinięcia. Test przewija teraz obszar do końca i wraca do przycisku planu. Lokalnie 27/27 zaliczone. [Pierwszy CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47221270313/job/144663915398)

Automatyczny przegląd zatrzymał lokalny start Fluttera w kontynuacji po próbie kontaktu z adresem metadanych instancji `169.254.169.254`. Dowód testu na bieżącym kodzie pochodzi z istniejącego zadania Flutter w GitHub Actions z atrapą klienta HTTP. Node zaliczył lokalnie 150/150. [CI kontynuacji](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47421505511)

Krok QA zaliczył cztery scenariusze widgetów powrotu. Pierwszy przebieg osobnego kroku zrzutów zgłosił `none: missing price £39` po odczycie drzewa dostępności przed załadowaniem widoku. Runner czeka teraz na cenę lub właściwy komunikat ograniczenia przed asercją i zrzutem. [Krok QA i log zrzutów](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47421505511/job/145351006413) · [Runner zrzutów](../tools/garage-billing-visual.mjs)

## 4. Wyniki

Rozpakowano paczkę i potwierdzono wszystkie dziewięć wpisów manifestu. Wstępny import objął pliki ekranu, flagę, wpis menu właściciela i uruchomienie testu kontraktu w CI.

### Z1. Ekran zakupu Garage

Flutter 3.50.1 i Dart 3.14.0 z przypiętego toolchainu. Analiza zakończyła się bez błędów i ostrzeżeń, z 10 709 komunikatami w kategorii info. Po korekcie 27 testów ekranu, w tym scenariusze 320 px w 12 językach, zakończyło się powodzeniem. Cały lokalny zestaw zaliczył 1136 testów i pominął 1. Kompilacja web z flagami Garage i Ecosystem QA wygenerowała `build/web/main.dart.js`. [Ponowne CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47222697940)

Po rozpoznaniu `portal=garage&garage_billing=success` aplikacja sprawdza dostęp do warsztatu i otwiera ekran **Subskrypcja** właściciela przy włączonej fladze Garage Billing. Przy jednym warsztacie otwarcie następuje automatycznie. Przy kilku najpierw użytkownik wybiera warsztat. Powrót z Subskrypcji prowadzi do Garage. Znak sukcesu jest zużywany raz dla tego wejścia i nie przyznaje dostępu. Stan odczytuje RPC uprawnień wybranego warsztatu. Rzeczywisty powrót ze Stripe Sandbox pozostaje do sprawdzenia. [Kod nawigacji](../lib/ecosystem/ecosystem_gate.dart) · [Test widgetu](../test/ecosystem_auth_routes_test.dart) · [CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47421505511)

### Z2. Próba migracji na schemacie produkcji

**Bramka Z2 zaliczona w zawężonym zakresie.** Wymagany przebieg obejmuje trzy migracje po kolei na gałęzi Supabase reprezentującej prod lub na odtworzonym schemacie prod w izolacji, dwa wskazane skrypty SQL i worker w trybie `test`. Pozostałych 25 skryptów nie uruchamiano w tej próbie. Historyczny wynik 0/27 dotyczy poprzedniego układu wykonania. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md#1-próba-na-schemacie-i-decyzja-o-oknie) · [Wynik poprzedniego badania](https://github.com/jdrynko-hue/FleetPilot/blob/27dc1d3202ab9484d23322683174cdff5540d09e/docs/NOCNY_RAPORT_2026-12-04.md#z2-próba-migracji-na-schemacie-produkcji)

Metadane produkcyjnego PostgreSQL 17.11 odczytano z `pg_catalog` przez `BEGIN READ ONLY`. Na lokalnym PostgreSQL 17.12 odtworzono 87 tabel, 150 funkcji, 140 FK, 65 polityk, triggery oraz uprawnienia w objętych próbą schematach. Przed migracjami potwierdzono brak nowych obiektów oraz 0 wierszy Auth i firm. Usługi zarządzane Supabase, w tym `pg_cron`, `pg_net` i `supabase_vault`, były poza próbą. Worker działał z lokalnymi RPC i atrapą transportu Resend.

| Krok | Wynik | Dowód |
|---|---|---|
| `20261203120000` Fleet | PASS | Utworzono funkcję kolejki. [Migracja](../supabase/migrations/20261203120000_flotaryx_production_email_reminders.sql) |
| `20261203130000` Garage Billing | PASS | Utworzono obiekty Garage. PostgreSQL zgłosił `schema "garage_private" already exists, skipping` dla `CREATE SCHEMA IF NOT EXISTS`. [Migracja](../supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql) |
| `20261203140000` okres łaski | PASS | Dodano `past_due_since` i zmieniono RPC. [Migracja](../supabase/migrations/20261203140000_flotaryx_garage_billing_past_due_grace.sql) |
| `garage_billing_grace.sql` | PASS | `garage billing grace: OK`. [Skrypt](../tests/garage_billing_grace.sql) |
| `garage_billing_reminders_integration.sql` | PASS | `PASS: Garage Billing and Fleet reminders in disposable PostgreSQL`. [Skrypt](../tests/garage_billing_reminders_integration.sql) |
| Worker przypomnień | PASS | `mode=test`, 24 powiadomienia, 12 przetworzonych, 12 syntetycznych wysyłek, 0 błędów. Ponowienie zwróciło same zera. [Worker](../supabase/functions/fleetpilot-daily-reminders/index.ts) |

W obu skryptach dostosowano w pamięci przygotowanie danych do odtworzonego schematu. Dodano użytkowników Auth, ustawiono identyfikator właściciela dla triggera Garage, wykorzystano automatycznie utworzone członkostwo właściciela oraz uzupełniono jawne kolumny i zależności Fleet. Asercje skryptów zachowano. Worker użył 12 unikatowych kluczy idempotencji, a 12 powiadomień dla drugiego adresata pozostało w kolejce. Po rollbackach było 0 wierszy Auth, firm i powiadomień testowych. `enforcement_enabled` pozostało `false` na kopii.

#### Trzy klucze obce firm w QA i produkcji

Odczyt `pg_constraint`, `pg_class` i `pg_attribute` z 4 grudnia 2026 potwierdził w obu środowiskach trzy zwalidowane, nieodraczalne FK. Każdy wskazuje `public.companies(id)`. Skutki wynikają z deklaracji FK. Porównanie wykonano bez `DELETE`.

| Tabela i kolumna | Nazwa FK | Produkcja | QA |
|---|---|---|---|
| `public.driver_vehicle_checks.company_id` | `driver_vehicle_checks_company_id_fkey` | `CASCADE` usuwa zależne rekordy kontroli firmy. | `NO ACTION` blokuje usunięcie firmy, jeśli odwołania pozostają. |
| `public.fleet_documents.company_id` | `fleet_documents_company_id_fkey` | `CASCADE` usuwa zależne rekordy dokumentów firmy. | `NO ACTION` blokuje usunięcie firmy, jeśli odwołania pozostają. |
| `public.vehicle_change_requests.company_id` | `vehicle_change_requests_company_id_fkey` | `CASCADE` usuwa zależne wnioski firmy o zmianę pojazdu. | `NO ACTION` blokuje usunięcie firmy, jeśli odwołania pozostają. |

### Z3. Starsze rekordy `past_due`

Dla `past_due_since IS NULL` oraz dokładnie po 72 h kod zwraca `entitled=false`, `in_grace=false` i `payment_issue=true`, co potwierdzają rozszerzone asercje [testu SQL](../tests/garage_billing_grace.sql).

### Z4. Zrzuty ekranu zakupu

Dedykowany build Flutter z flagą Garage uruchomił rzeczywisty ekran z syntetyczną odpowiedzią `garage_workspace_entitlement`. Chromium wykonał 42 scenariusze, po jednym odczycie RPC na zrzut. Sprawdzono siedem stanów w PL/PLN, EN/GBP i DE/EUR przy 320 i 1280 px. Stan kraju bez obsługi używa US w każdym języku. Sprawdzono ceny, ukrycie oferty przed osobą bez roli właściciela i dla US oraz brak zgłoszonych błędów przeglądarki i układu. Pozostałe języki obejmują testy widgetów Z1. Kroki renderowania i publikacji w CI zakończyły się sukcesem dla `9c49046`. Artefakt ma 1 253 876 bajtów, identyfikator `15789352320` i wygaśnie 11 grudnia 2026. [Runner Chromium](../tools/garage-billing-visual.mjs) · [Zielone zadanie Flutter](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/job/144717451354) · [Artefakt](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320)

Na sprawdzonych zrzutach tekst mieści się w elementach i elementy się nie nakładają. Przycisk planu rocznego przy 320 px zawija się w dwóch wierszach we wszystkich trzech językach. Na desktopie karty i przełącznik zajmują niemal całą szerokość, przez co przyciski wyboru planu są małe względem kart. Daty końca okresu i próby mają format `YYYY-MM-DD` we wszystkich trzech językach. Stan anulowania pokazuje aktywny abonament i datę końca. [Dane scenariuszy](../tools/garage-billing-visual.mjs) · [Formatowanie widoku](../lib/garage/garage_billing_screen.dart)

### Z5. Macierz rynków

Zestawiono 29 krajów dla Fleet, Garage i Booking. Porównanie kodu Flutter, funkcji Checkout i migracji Garage zwróciło te same 23 kraje z mapowaniem GBP/PLN/EUR. CZ, HU, RO i UA nie mają mapowania rozliczeń w Flotaryx, choć Stripe wymienia odpowiednie waluty płatności kartą. LT rozlicza się w EUR w kodzie i nie ma języka `lt`. Nie znaleziono `markets.tsv` ani `DECYZJE.md` w repozytorium i dwóch eksportach z 3 grudnia. Zgody handlowe, dane sprzedawcy i gotowość produkcyjnych katalogów Booking pozostają niezweryfikowane. [Macierz, źródła kodu i dokumentacja Stripe](MARKET_MATRIX_DRAFT.md)

### Z6. Inwentaryzacja tłumaczeń

Skan wskazał 17 plików i 166 dopasowań pl/en w całym repozytorium. Pięć ekranów daje 156 dopasowań automatycznych. Ręcznie zweryfikowany wykaz tych pięciu ekranów liczy 166 wystąpień i 161 różnych treści EN. Założenie do planowania to 150–160 kluczy × 10 języków, czyli 1500–1600 tłumaczeń. Obliczenie uwzględnia możliwość ponownego wykorzystania wspólnych kluczy. Statusy i błędy zwracane dynamicznie opisano osobno. [Lista treści ze wskazaniem linii](I18N_INVENTORY.md) · [Skan źródłowy](../tools/i18n_inventory.mjs)

### Z7. Plan wdrożenia

Rozpisano kolejność próby, kopii/PITR, migracji, instalacji funkcji z wyłączonym Garage, prób przypomnień i oddzielnej zgody na Stripe Live. Każdy etap ma kryterium przejścia, zatrzymania i wycofania. Dwa bloki SQL z planu zaliczyły próbę w transakcjach `READ ONLY` na syntetycznym PostgreSQL 17.5. Warunek techniczny Z2 jest zaliczony w zakresie opisanym w tym raporcie. Produkcyjny krok nadal wymaga zgody właściciela na okno i weryfikacji kopii/PITR. [Runbook wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 5. Do decyzji właściciela

- Zatwierdzenie sprzedawcy, krajów, języków dokumentów i zakresu katalogu Booking. [Macierz](MARKET_MATRIX_DRAFT.md)
- Kolejne zgody po zamknięciu bramek obejmują okno DB z kopią/PITR, wersje funkcji, wysyłkę przypomnień do odbiorców oraz osobną decyzję o cenach i Stripe Live. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 6. NIEZWERYFIKOWANE

- Konfiguracja zarządzanych usług Supabase, w tym harmonogram przypomnień, pozostaje poza wykonaną próbą lokalną. [Z2](#z2-próba-migracji-na-schemacie-produkcji)
- Rzeczywisty powrót Stripe do ekranu Garage, dostarczenie e-maila przez Resend w serii nocnej i gotowość ustawień produkcyjnych. Sandbox E2E i warunki późniejszej weryfikacji są opisane w planie. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 7. Posprzątane

Bazy Z2, Z3 i Z7 zamknięte. Katalogi klastrów natywnych usunięte, przejściowy DDL i klony WASM zwolnione z pamięci. Tymczasowe kopie zrzutów Z4 usunięto po potwierdzeniu artefaktu CI. W nocy nie utworzono zegarów ani klientów Stripe Sandbox. W kontynuacji również zamknięto i usunięto lokalny klaster i zwolniono metadane. Worker użył atrapy transportu wiadomości. [Artefakt Z4](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320)

## NASTĘPNE:

1. Zweryfikować rzeczywisty powrót Stripe Garage w Sandbox i dostarczenie testowej wiadomości w osobno zatwierdzonej izolacji. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)
2. Zapisać decyzje właściciela o sprzedawcy, rynkach i kolejnych etapach wdrożenia. Przed pierwszą migracją potwierdzić okno i kopię/PITR.
