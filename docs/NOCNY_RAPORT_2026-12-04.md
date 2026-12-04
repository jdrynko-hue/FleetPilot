# Flotaryx — raport końcowy 2026-12-04

## 1. Podsumowanie

Ostatnia aktualizacja **02:05 GMT**. Nocny [draft #300](https://github.com/jdrynko-hue/FleetPilot/pull/300) bazuje na commicie `d387874` z PR #299. Z1 i Z3–Z7 wykonano, a pełna regresja CI oraz publikacja 42 zrzutów Z4 są potwierdzone. W Z2 trzy migracje przeszły w izolacji, a worker obsłużył 70 syntetycznych wysyłek. Dwa skrypty SQL przeszły na natywnym PostgreSQL po uzupełnieniu syntetycznych rekordów Auth. Pełna regresja na odtworzonym schemacie produkcji pozostaje bramką wydania. [Pełne CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961)

## 2. Zadania

| Zadanie | Status | Dowód | Uwagi |
|---|---|---|---|
| Z1 Ekran zakupu | ZROBIONE I PRZETESTOWANE | [Zielony CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47223064208) | Node 150/150, Flutter lokalnie 1136 zaliczonych i 1 pominięty, ekran 27/27. Build z flagami QA wytworzony. Cały CI zaliczony. |
| Z2 Próba na schemacie produkcji | ZABLOKOWANE | [Wyniki](#z2-próba-migracji-na-schemacie-produkcji) | 3/3 migracje, worker i dwa ukierunkowane skrypty SQL zaliczone. Bramka pełnej regresji na schemacie produkcji pozostaje otwarta. |
| Z3 Rekordy past_due sprzed migracji | ZROBIONE I PRZETESTOWANE | [Asercje SQL](../tests/garage_billing_grace.sql) | Oba przypadki sprawdzone na syntetycznej bazie PostgreSQL 17.5. |
| Z4 Zrzuty ekranu | ZROBIONE I PRZETESTOWANE | [Artefakt GitHub Actions](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320) | 42/42 scenariusze. Artefakt wygasa 11 grudnia 2026. |
| Z5 Macierz rynków | ZROBIONE I PRZETESTOWANE | [Macierz](MARKET_MATRIX_DRAFT.md) | 87 wierszy dla 29 krajów i trzech modułów. 23 mapowania płatności zgodne między UI, funkcją Checkout i SQL Garage. |
| Z6 Inwentaryzacja tłumaczeń | ZROBIONE I PRZETESTOWANE | [Inwentaryzacja](I18N_INVENTORY.md) | Uruchomiono skan z paczki i zweryfikowano 166 pozycji w pięciu plikach. |
| Z7 Plan wdrożenia | ZROBIONE I PRZETESTOWANE | [Plan](PLAN_WDROZENIA_PRODUKCJA.md) | Zweryfikowane bloki SQL do odczytu w bazie jednorazowej. |

## 3. Błędy i odstępstwa

Pierwszy Flutter CI zgłosił `Found 0 widgets with key [garage_billing_trial]`. Lista była wirtualizowana, a test przy 320 px oczekiwał wyrenderowania stopki bez przewinięcia. Test przewija teraz obszar do końca i wraca do przycisku planu. Lokalnie 27/27 zaliczone. [Pierwszy CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47221270313/job/144663915398)

## 4. Wyniki

Rozpakowano paczkę i potwierdzono wszystkie dziewięć wpisów manifestu. Wstępny import objął pliki ekranu, flagę, wpis menu właściciela i uruchomienie testu kontraktu w CI.

### Z1. Ekran zakupu Garage

Flutter 3.50.1 i Dart 3.14.0 z przypiętego toolchainu. Analiza zakończyła się bez błędów i ostrzeżeń, z 10 709 komunikatami w kategorii info. Po korekcie 27 testów ekranu, w tym scenariusze 320 px w 12 językach, zakończyło się powodzeniem. Cały lokalny zestaw zaliczył 1136 testów i pominął 1. Kompilacja web z flagami Garage i Ecosystem QA wygenerowała `build/web/main.dart.js`. [Ponowne CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47222697940)

Funkcja wysyła Stripe adres `/app/?portal=garage&garage_billing=success&session_id={CHECKOUT_SESSION_ID}`. Aplikacja interpretuje `portal=garage`. Przy jednym warsztacie przechodzi do jego modułu, a potwierdzenie zakupu jest wyświetlane po wejściu w **Więcej → Subskrypcja**. Historia checkoutu nie otwiera ekranu subskrypcji automatycznie. Przy wielu warsztatach użytkownik wybiera warsztat. To sprawdzenie kodu i testu bannera, bez rzeczywistego przekierowania Stripe w nocy. [Funkcja Checkout](https://github.com/jdrynko-hue/FleetPilot/blob/d387874da0baac1e3dce7311e5269be453577809/supabase/functions/flotaryx-garage-billing/index.ts#L202)

### Z2. Próba migracji na schemacie produkcji

Metadane PostgreSQL 17.11 odczytano wyłącznie w transakcjach `READ ONLY` z `pg_catalog`. W izolowanym PostgreSQL 17.5 odtworzono 1434 pozycji, w tym 85 tabel, 132 funkcje, 65 polityk i 221 wpisów odtworzenia uprawnień. Zebrane definicje obiektów aplikacyjnych odtworzyły się bez błędu. Pierwsza próba uruchomienia natywnego PostgreSQL 17.12 przerwała się na `could not create any Unix-domain sockets`; użyto PostgreSQL w pamięci. W tym silniku brakowało rozszerzeń `extension "pg_stat_statements" is not available`, `extension "supabase_vault" is not available`, `extension "pg_cron" is not available`, `extension "pg_net" is not available`. Próba nie obejmuje konfiguracji usług zarządzanych przez te rozszerzenia ani danych z produkcji.

| Migracja | Zastosowana czysto? | Błędy | Wniosek |
|---|---|---|---|
| `20261203120000` Fleet | Tak | Brak | Utworzono nowe RPC; kolejka przeszła próbę workera. |
| `20261203130000` Garage Billing | Tak | Brak | Zależności z produkcji dostępne, odtwarzanie tabel i indeksów bez kolizji. |
| `20261203140000` okres łaski | Tak | Brak | Dodanie kolumny i zastąpienie RPC wykonały się po poprzedniej migracji. |

Worker z zaślepionym transportem obsłużył 34 wiadomości w `test` (partie 10/10/10/4) i 36 w `live` (25/9 oraz 2 po dodaniu pojazdu). Ponowne wywołania zwróciły 0, a 70 kluczy idempotencji było unikatowych. Potwierdzono PL i EN w `live`, EN w `test` i EN przy przekazaniu de do formatera. CHECK profilu dopuszcza tylko pl/en. Na pustym schemacie `EXPLAIN` CTE zwrócił koszt 70,68, skany indeksowe i bitmapowe, `LockRows`, `Limit` i `ModifyTable`. To szacunek planera bez pomiaru czasu i obciążenia.

W odtworzonych grantach `claim` (test i live), `generate`, `complete` oraz zapis zdarzenia subskrypcji ma `service_role`. Odczyt `garage_workspace_entitlement` ma również `authenticated`, z kontrolą członkostwa w RPC. `anon` nie ma prawa wywołania żadnego z tych RPC.

Wykonano 27 plików SQL osobno na jednorazowych klonach po migracjach. **0/27 surowych plików przeszło w tym układzie.** Duża część skryptów buduje własny stan bazowy, a pozostałe wymagają przygotowania danych, ról lub zgodności ze schematem QA. To pozostawia otwartą bramkę regresji na schemacie produkcji. Wyniki odtworzenia trzech migracji i workera są niezależnie potwierdzone. Surowe błędy poniżej mają zachowane komunikaty. Silnik zwrócił dodatkowo `# 1743: aborting transaction 2202` przy pracy z plikami testowymi.

| Pliki w `tests/` | Pierwszy komunikat |
|---|---|
| `database_restore/seed.sql` | `syntax error at or near "\\"` |
| `database_restore/verify.sql` | `Fleet relationships missing` |
| `garage_assignment_rls.sql` | `function "require_mechanic_assignee" already exists with same argument types` |
| `garage_billing_grace.sql`, `garage_billing_reminders_integration.sql` | `insert or update on table "garage_workspaces" violates foreign key constraint "garage_workspaces_owner_user_id_fkey"` |
| `garage_billing_reminders_fixture.sql`, `garage_booking_incremental_upgrade.sql`, `garage_rls_isolation.sql` | `role "anon" already exists` |
| `garage_booking_directory_qa.sql` | `relation "booking_postcode_districts" already exists` |
| `garage_booking_recovery_rls.sql` | `permission denied for table garage_workspaces` |
| `garage_consumer_bookings_rls.sql` | `relation "garage_booking_profiles" already exists` |
| `garage_invites_diagnosis.sql` | `column "email" of relation "users" already exists` |
| `garage_mechanic_roster_rls.sql` | `relation "garage_booking_resource_audit" already exists` |
| `garage_quote_approval_rls.sql` | `relation "garage_quote_revisions" already exists` |
| `garage_repairbridge_rls.sql`, `repairbridge_fleet_fixture.sql` | `relation "companies" already exists` |
| `garage_resource_calendar_rls.sql` | `relation "garage_booking_open_hours" already exists` |
| `garage_storage_operation_compat.sql` | `query returned no rows` |
| `qa_driver_membership_isolation.sql` | `Fleet subscription is missing` |
| `qa_driver_rpc_fixture.sql`, `qa_driver_rpc_local_schema.sql` | `column "check_type" of relation "driver_vehicle_checks" already exists` |
| `qa_driver_rpc_isolation.sql` | `Manager permission required` |
| `qa_fk_delete_parity.sql` | `Wrong composite FK delete action for qa_documents_vehicle_fk` |
| `qa_fleet_auth_bootstrap.sql` | `schema "auth" already exists` |
| `qa_fleet_rls_fixture.sql`, `qa_fleet_storage_local_tables.sql` | `relation "fleet_documents" already exists` |
| `qa_fleet_rls_isolation.sql` | `Missing company-scoped integrity constraints` |

Odczyt `pg_catalog` w QA i prod z 4 grudnia potwierdził osiem odpowiadających sobie złożonych FK z tym samym zachowaniem usuwania, pod różnymi nazwami. `qa_fk_delete_parity.sql` oczekuje dokładnych nazw QA, a `qa_fleet_rls_isolation.sql` liczy prefiks `qa_`. Złożony klucz unikatowy kontroli pojazdu istnieje w obu środowiskach pod różną nazwą. Trzy osobne FK firm mają `ON DELETE CASCADE` na prod i domyślne `NO ACTION` w QA. W obu środowiskach RLS dla `garage_workspaces` jest włączone, `authenticated` ma SELECT i nie ma bezpośredniego INSERT. To wyjaśnia błąd przygotowania danych w skrypcie Booking Recovery. [Test FK](../tests/qa_fk_delete_parity.sql) · [Test RLS Fleet](../tests/qa_fleet_rls_isolation.sql) · [Test Booking](../tests/garage_booking_recovery_rls.sql)

Na jednorazowym natywnym PostgreSQL 17.12 uruchomionym tylko na loopbacku odtworzono minimalny fixture z kluczem `garage_workspaces.owner_user_id` do syntetycznego `auth.users`. Wykonano trzy migracje w kolejności i oba skrypty `garage_billing_reminders_integration.sql` oraz `garage_billing_grace.sql`. Oba przeszły po jednorazowym dodaniu brakujących właścicieli wewnątrz transakcji testowych. Po rollbacku w `auth.users` pozostało 0 wierszy. Skrypty repo i migracje pozostawiono bez dalszych zmian. Ta próba obejmuje docelową zależność właściciela i dostępne `pg_stat_statements`. Pakiet natywny nie zawierał `supabase_vault`, `pg_cron` i `pg_net`. [Skrypt integracyjny](../tests/garage_billing_reminders_integration.sql) · [Asercje łaski](../tests/garage_billing_grace.sql) · [Natywne CI na podstawowym fixture](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/job/144717277989)

Przed wydaniem potrzebna jest regresja z przygotowaniem danych zgodnym z rzeczywistymi FK i grantami oraz ocena trzech różnic w usuwaniu rekordów firm. Wyniki katalogu wyjaśniają błędy o nazwach FK i liczbie kluczy QA. Sam taki błąd nie uzasadnia migracji produkcyjnej.

### Z3. Starsze rekordy `past_due`

Dla `past_due_since IS NULL` oraz dokładnie po 72 h kod zwraca `entitled=false`, `in_grace=false` i `payment_issue=true`, co potwierdzają rozszerzone asercje [testu SQL](../tests/garage_billing_grace.sql).

### Z4. Zrzuty ekranu zakupu

Dedykowany build Flutter z flagą Garage uruchomił rzeczywisty ekran z syntetyczną odpowiedzią `garage_workspace_entitlement`. Chromium wykonał 42 scenariusze, po jednym odczycie RPC na zrzut. Sprawdzono siedem stanów w PL/PLN, EN/GBP i DE/EUR przy 320 i 1280 px. Stan kraju bez obsługi używa US w każdym języku. Sprawdzono ceny, ukrycie oferty przed osobą bez roli właściciela i dla US oraz brak zgłoszonych błędów przeglądarki i układu. Pozostałe języki obejmują testy widgetów Z1. Kroki renderowania i publikacji w CI zakończyły się sukcesem dla `9c49046`. Artefakt ma 1 253 876 bajtów, identyfikator `15789352320` i wygaśnie 11 grudnia 2026. [Runner Chromium](../tools/garage-billing-visual.mjs) · [Zielone zadanie Flutter](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/job/144717451354) · [Artefakt](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320)

Na sprawdzonych zrzutach tekst mieści się w elementach i elementy się nie nakładają. Przycisk planu rocznego przy 320 px zawija się w dwóch wierszach we wszystkich trzech językach. Na desktopie karty i przełącznik zajmują niemal całą szerokość, przez co przyciski wyboru planu są małe względem kart. Daty końca okresu i próby mają format `YYYY-MM-DD` we wszystkich trzech językach. Stan anulowania pokazuje aktywny abonament i datę końca. [Dane scenariuszy](../tools/garage-billing-visual.mjs) · [Formatowanie widoku](../lib/garage/garage_billing_screen.dart)

### Z5. Macierz rynków

Zestawiono 29 krajów dla Fleet, Garage i Booking. Porównanie kodu Flutter, funkcji Checkout i migracji Garage zwróciło te same 23 kraje z mapowaniem GBP/PLN/EUR. CZ, HU, RO i UA nie mają mapowania rozliczeń w Flotaryx, choć Stripe wymienia odpowiednie waluty płatności kartą. LT rozlicza się w EUR w kodzie i nie ma języka `lt`. Nie znaleziono `markets.tsv` ani `DECYZJE.md` w repozytorium i dwóch eksportach z 3 grudnia. Zgody handlowe, dane sprzedawcy i gotowość produkcyjnych katalogów Booking pozostają niezweryfikowane. [Macierz, źródła kodu i dokumentacja Stripe](MARKET_MATRIX_DRAFT.md)

### Z6. Inwentaryzacja tłumaczeń

Skan z paczki wskazał 17 plików. Przegląd pięciu wskazanych ekranów z analizą składni Dart wykazał 166 miejsc i 161 różnych treści EN. Założenie do planowania to 150–160 kluczy × 10 języków, czyli 1500–1600 tłumaczeń. Obliczenie uwzględnia możliwość ponownego wykorzystania wspólnych kluczy. Statusy i błędy zwracane dynamicznie opisano osobno. [Lista treści ze wskazaniem linii](I18N_INVENTORY.md) · [Skan źródłowy](../tools/i18n_inventory.mjs)

### Z7. Plan wdrożenia

Rozpisano kolejność próby, kopii/PITR, migracji, instalacji funkcji z wyłączonym Garage, prób przypomnień i oddzielnej zgody na Stripe Live. Każdy etap ma kryterium przejścia, zatrzymania i wycofania. Dwa bloki SQL z planu zaliczyły próbę w transakcjach `READ ONLY` na syntetycznym PostgreSQL 17.5. Status wyjściowy przed migracjami to STOP. [Runbook wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 5. Do decyzji właściciela

- Zatwierdzenie sprzedawcy, krajów, języków dokumentów i zakresu katalogu Booking. [Macierz](MARKET_MATRIX_DRAFT.md)
- Kolejne zgody po zamknięciu bramek obejmują okno DB z kopią/PITR, wersje funkcji, wysyłkę przypomnień do odbiorców oraz osobną decyzję o cenach i Stripe Live. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 6. NIEZWERYFIKOWANE

- Regresja Z2 w pełnym Supabase PostgreSQL 17 i uzupełnione asercje na prawdziwym schemacie z danymi syntetycznymi. [Z2](#z2-próba-migracji-na-schemacie-produkcji)
- Rzeczywisty powrót Stripe do ekranu Garage, dostarczenie e-maila przez Resend w serii nocnej i gotowość ustawień produkcyjnych. Sandbox E2E i warunki późniejszej weryfikacji są opisane w planie. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)

## 7. Posprzątane

Bazy Z2, Z3 i Z7 zamknięte. Katalogi klastrów natywnych usunięte, przejściowy DDL i klony WASM zwolnione z pamięci. Tymczasowe kopie zrzutów Z4 usunięto po potwierdzeniu artefaktu CI. W nocy nie utworzono zegarów ani klientów Stripe Sandbox. Z2 używało zaślepionego transportu wiadomości. [Artefakt Z4](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47236544961/artifacts/15789352320)

## NASTĘPNE:

1. Przed decyzją o wdrożeniu wykonać pełną regresję Z2 w izolowanym Supabase PostgreSQL 17, z odpowiednim przygotowaniem danych, asercjami po semantyce FK i sprawdzeniem usuwania rekordów firm.
2. Zweryfikować powrót Stripe Garage w Sandbox i dostarczenie testowej wiadomości przez Resend w zatwierdzonej izolacji. [Plan wdrożenia](PLAN_WDROZENIA_PRODUKCJA.md)
3. Uzyskać zapisane decyzje właściciela o sprzedawcy, rynkach i kolejnych etapach wdrożenia.
