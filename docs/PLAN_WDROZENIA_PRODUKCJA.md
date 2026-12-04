# Flotaryx — plan wdrożenia produkcyjnego

**Przed pierwszą migracją produkcyjną wymagane są wynik Z2 i zgoda właściciela na okno wdrożenia.** Lokalna próba Z2 z 4 grudnia 2026 zaliczyła trzy migracje w kolejności, dwa wskazane skrypty SQL i worker przypomnień w trybie `test`. Harmonogram, backup/PITR i wersje usług produkcyjnych podlegają weryfikacji w zatwierdzonym oknie. [Z2 i wyniki SQL](NOCNY_RAPORT_2026-12-04.md#z2-próba-migracji-na-schemacie-produkcji) · [Runbook wydania](production-release-runbook.md)

Projekt docelowy to `wqhymmtiawfwjikdaujo`. Każda zgoda identyfikuje zakres, SHA, projekt, operatora, okno w Europe/London i osobę odpowiedzialną za przywrócenie. Otwarty draft #300 bazuje na drafcie #299. Plan zakłada zakończenie przeglądu obydwu PR przed publikacją; ustawienia GitHub, wdrożenie, produkcyjne wiadomości i płatności wymagają właściwych zgód. [PR #299](https://github.com/jdrynko-hue/FleetPilot/pull/299) · [PR #300](https://github.com/jdrynko-hue/FleetPilot/pull/300)

## 1. Próba na schemacie i decyzja o oknie

- Przygotuj oddzielną gałąź Supabase reprezentującą aktualny schemat produkcji albo odtwórz schemat produkcji w izolacji. Użyj wyłącznie syntetycznych wierszy Auth, Garage i Fleet. Przed próbą zapisz pochodzenie schematu i potwierdź, że żaden z trzech kroków migracji nie został już zastosowany.
- Zastosuj kolejno `20261203120000`, `20261203130000` i `20261203140000`. Następnie uruchom `tests/garage_billing_grace.sql` i `tests/garage_billing_reminders_integration.sql` z danymi testowymi zgodnymi z odtworzonymi ograniczeniami oraz worker przypomnień w trybie `test`. Dowód przejścia obejmuje trzy wyniki migracji, wyniki obu skryptów i odpowiedź workera. Pozostałe 25 skryptów SQL uruchamia się na ich własnych schematach testowych. [Test łaski](../tests/garage_billing_grace.sql) · [Test integracyjny](../tests/garage_billing_reminders_integration.sql) · [Worker przypomnień](../supabase/functions/fleetpilot-daily-reminders/index.ts)
- Zachowaj oddzielne dowody Garage Sandbox dla właściwego konta i `livemode=false`, w tym Test Clock, ponowienie zdarzenia i HTTP 409. [Workflow Garage Sandbox](../.github/workflows/garage-billing-sandbox-e2e.yml)
- Potwierdź czas ostatniej kopii i zakres PITR w Supabase, identyfikator odtwarzania, akceptowane RPO/RTO oraz wynik próby odzyskania w izolacji. Przywrócenie w miejscu zastępuje stan bazy, może utracić zapisy po wybranym punkcie i powoduje przerwę. Osobno udokumentuj odtwarzanie plików Storage oraz wersji Edge, harmonogramu i konfiguracji. [Supabase — kopie i PITR](https://supabase.com/docs/guides/platform/backups)
- STOP przy niezgodności SHA, nieudanej próbie Z2, braku dowodu przywrócenia lub braku podpisanej zgody na okno. Wycofanie polega na zakończeniu próby, zamknięciu izolowanej bazy i ponowieniu przeglądu.

## 2. Trzy migracje w zatwierdzonym oknie

| Kolejność | Zmiana | Kryterium odczytu po kroku |
|---|---|---|
| 1 | `20261203120000_flotaryx_production_email_reminders.sql` | Istnieje `fleetpilot_claim_email_alerts(integer)`, uprawnienie wykonania ma wyłącznie `service_role` spośród ról API. Testowe RPC pozostaje dostępne dla workera. |
| 2 | `20261203130000_flotaryx_garage_billing_production.sql` | Istnieją tabele i RPC Garage, w tym jeden wiersz ustawień z `enforcement_enabled=false`. Nowy rekord domyślnie ma `billing_mode=live` i sam ten stan nie włącza funkcji Edge. |
| 3 | `20261203140000_flotaryx_garage_billing_past_due_grace.sql` | Jest kolumna `past_due_since` i aktualne definicje funkcji z kroku 3. Zachowana jest kontrola wykonania i okno 72 h z ostrą granicą. |

Operator zapisuje stan rejestru przed i po każdym kroku, weryfikuje zakres narzędzia migracji i zatrzymuje się przy dodatkowej oczekującej migracji, wyjątku lub niezgodności katalogu. Przy błędzie ustala stan transakcji i faktycznie zapisane wersje przed powtórzeniem. Przy wycofaniu pozostawia wyłączonych konsumentów nowego schematu, zachowuje tabele i przygotowuje przejrzaną migrację naprawczą. Przywrócenie bazy z PITR jest decyzją awaryjną właściciela po ocenie zapisów do odzyskania, przerwy i spójności usług. [Migracja Fleet](../supabase/migrations/20261203120000_flotaryx_production_email_reminders.sql) · [Migracja Garage](../supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql) · [Migracja łaski](../supabase/migrations/20261203140000_flotaryx_garage_billing_past_due_grace.sql)

## 3. Wersje Edge z wyłączonym Garage Billing

Za osobną zgodą zapisz wersje bieżących funkcji i zainstaluj zatwierdzone `flotaryx-garage-billing` i `flotaryx-garage-stripe-webhook` z `GARAGE_BILLING_ENABLED=false`. Webhook Garage przyjmuje zapytania Stripe zabezpieczone podpisem i ma konfigurację gateway `verify_jwt=false`. Billing uwierzytelnia konto, sprawdza rolę właściciela i kontroluje `GARAGE_APP_ORIGIN`. W sprawdzonej wersji app flagi `FLOTARYX_GARAGE_BILLING_PRODUCTION` i `FLOTARYX_ECOSYSTEM_PRODUCTION` oba muszą być aktywne, by pokazać subskrypcję na prod. Produkcyjny build startuje z wyłączoną flagą subskrypcji. [Funkcja Garage](../supabase/functions/flotaryx-garage-billing/index.ts) · [Webhook Garage](../supabase/functions/flotaryx-garage-stripe-webhook/index.ts) · [Flagi Flutter](../lib/core/app_config.dart) · [Workflow publikacji](../.github/workflows/deploy.yml) · [Supabase — wdrażanie funkcji](https://supabase.com/docs/guides/functions/deploy)

Po wdrożeniu porównaj w panelu identyfikatory wersji i ustawienia, sprawdź poprzednio działające ścieżki Fleet i Garage, i potwierdź w izolacji, że wyłączony Garage zwraca 503 przed dostępem do Stripe. STOP przy ekspozycji Checkout albo zmianie istniejącego Fleet. Wycofanie polega na użyciu zachowanej wersji danej funkcji lub pozostawieniu jej wyłączonej, z zachowaniem aktualnego schematu. Na tym etapie nie ma zdarzeń Stripe Garage z nowych płatności.

## 4. Przypomnienia do właściciela, potem osobna zgoda na odbiorców

1. Przed wdrożeniem workera sprawdź istniejący harmonogram i kolejne zaplanowane wywołanie. W oknie przełączania uzgodnij jednego wykonawcę zadania oraz ewentualne wstrzymanie jego harmonogramu. Wersja testowa używa `REMINDERS_MODE=test`, `RESEND_TEST_EMAIL` wskazującego skrzynkę właściciela i nadawcy `Flotaryx <onboarding@resend.dev>`. Istniejący sygnał zadania jest weryfikowany po stronie workera. Samo uruchomienie generuje powiadomienia i rezerwuje rekordy przed wysyłką. Zgoda na próbę obejmuje ten zapis. Jeśli istnieje więcej niż jeden rekord kwalifikujący się do testu, wykonaj próbę z jednym rekordem w izolacji. [Worker](../supabase/functions/fleetpilot-daily-reminders/index.ts)
2. W izolacji z jednym syntetycznym zgłoszeniem na próbę sprawdź tryby test i live, PL oraz EN, odbiorcę właściciela, nadawcę, temat, link i zdarzenie `email.delivered`. W trybie test nadawca jest stały. Pozycję licznika `sent` worker zapisuje po HTTP 2xx od Resend. `email.delivered` potwierdza przyjęcie przez serwer pocztowy odbiorcy. [Resend — zdarzenia pocztowe](https://resend.com/docs/webhooks/event-types)
3. Przed osobną zgodą na `REMINDERS_MODE=live` zweryfikuj domenę i akceptowaną treść wiadomości, wielkość i wiek zaległej kolejki, odbiorców z aktywnym opt-in, planem, rolą i potwierdzonym adresem. Zweryfikuj jeden harmonogram i skoreluj pierwszą partię z Resend. `REMINDERS_FROM` wymaga adresu z `flotaryx.com`. Profile produkcyjne w próbie Z2 dopuszczały pl/en, a inne wartości przekazane do formatera dają EN. [Zapytanie kwalifikacji](../supabase/migrations/20261203120000_flotaryx_production_email_reminders.sql) · [Wynik Z2](NOCNY_RAPORT_2026-12-04.md#z2-próba-migracji-na-schemacie-produkcji)
4. STOP przy niezgodnym adresacie, sygnale o wysyłce mimo opt-out, duplikacie, nietypowej liczbie wiadomości lub braku potwierdzenia testu. Wycofanie zaczyna się od wstrzymania kolejnych uruchomień i powrotu do testowej konfiguracji albo zachowanej wersji. Uruchomienie w toku może dokończyć pracę. Rozlicz wykorzystane próby i generowane pozycje bez kasowania lub masowego resetowania kolejki. Wiadomości przyjętej przez dostawcę nie można cofnąć przez przywrócenie bazy.

## 5. Osobna decyzja o katalogu Stripe Live i płatnościach

Warunek rozpoczęcia to osobna pisemna zgoda na Stripe Live i wspólną publikację handlową Flotaryx, aktualne dowody hosted Sandbox oraz decyzje o krajach, sprzedawcy, podatkach, cenniku, treściach prawnych i obsłudze zwrotów. Wątpliwości co do rynku lub dokumentów blokują udostępnienie płatności dla danego rynku. [Macierz](MARKET_MATRIX_DRAFT.md) · [Zakres wydania](flotaryx-garage-roadmap.md)

- Najpierw w zatwierdzonym zakresie powiąż zatwierdzone ceny i interwały z modułem Garage i ustawieniami `stripe_mode=live`. Zweryfikuj kwotę, walutę, produkt, aktywność i zgodność ID. Osobny endpoint webhooka Garage ma zdarzenia `checkout.session.completed` oraz `customer.subscription.created/updated/deleted`. Skonfiguruj format zdarzeń zgodny ze sprawdzonym handlerem i własny sekret podpisu, zgodny z trybem. Zachowaj oddzielność endpointu Fleet. [Generator katalogu Garage](../scripts/garage_stripe_prices.mjs) · [Kod webhooka](../supabase/functions/flotaryx-garage-stripe-webhook/index.ts) · [Stripe — klucze](https://docs.stripe.com/keys) · [Stripe — webhooki](https://docs.stripe.com/webhooks)
- Dopiero po zgodności trybu Edge z `billing_mode` oraz zakończonej weryfikacji katalogu można dopuścić publikację oznaczonego SHA i otwarcie Checkout. Zachowaj `enforcement_enabled=false`. Uprawnienie do egzekwowania należy do odrębnej decyzji. Po publikacji sprawdź odbiór zdarzeń, brak duplikatów, mapowanie statusów i dostęp do portalu klienta. Wątpliwość co do trwającej płatności jest wskazaniem do sprawdzenia jej stanu przed ponowieniem.
- STOP przy niewłaściwym koncie, cenie, trybie lub błędzie webhooka. W pierwszej kolejności zatrzymaj dostęp do nowego Checkout i cofnij interfejs do znanej wersji. Zachowaj przetwarzanie zdarzeń istniejących subskrypcji przez sprawne wydanie webhooka. `GARAGE_BILLING_ENABLED=false` wyłącza także webhook i portal, więc po pojawieniu się klientów wymaga koordynacji z kolejką ponowień i obsługą subskrypcji. Zachowaj księgę zdarzeń Stripe. Obciążenia, faktury i powiadomienia stanowią historię. Zwrot lub korekta wymagają osobnego działania. [Stripe — ponowienia i kolejność zdarzeń](https://docs.stripe.com/webhooks#event-delivery-behaviors)

## Weryfikacja tylko do odczytu

Lokalne polecenia do porównania dokładnego SHA i uruchomień. Argumenty `REVIEWED_SHA` i `REVIEWED_MIGRATION_BASE` operator podstawia z protokołu zgody. Dostęp do repozytorium i usług jest już skonfigurowany. W konsoli Supabase porównaj jawnie identyfikator projektu.

```bash
git show --no-patch --format='%H %T %s' "$REVIEWED_SHA"
git diff --name-status "$REVIEWED_MIGRATION_BASE" "$REVIEWED_SHA" -- supabase/migrations
gh run list --repo jdrynko-hue/FleetPilot --commit "$REVIEWED_SHA"
supabase functions list --remote=wqhymmtiawfwjikdaujo
```

W sesji PostgreSQL rola i połączenie są tylko do odczytu. Przed i po zmianie uruchom właściwe zapytania w transakcji. Poniższa lista RPC pokazuje wyłącznie uprawnienia ról API.

```sql
BEGIN READ ONLY;
SHOW transaction_read_only;
SHOW server_version;

SELECT to_regclass('supabase_migrations.schema_migrations') AS migration_ledger,
       to_regclass('public.fleet_notifications') AS fleet_notifications,
       to_regclass('public.fleet_notification_preferences') AS fleet_preferences,
       to_regclass('garage_private.billing_settings') AS garage_settings,
       to_regclass('garage_private.billing_subscriptions') AS garage_subscriptions;

SELECT p.proname, pg_get_function_identity_arguments(p.oid) AS arguments,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role
FROM pg_proc AS p
JOIN pg_namespace AS n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('fleetpilot_claim_email_alerts',
                    'fleetpilot_claim_test_email_alerts',
                    'fleetpilot_complete_email_alert',
                    'fleetpilot_generate_notifications',
                    'garage_workspace_entitlement',
                    'garage_billing_apply_subscription_event')
ORDER BY 1, 2;

SELECT table_schema, table_name, column_name, data_type, is_nullable
FROM information_schema.columns
WHERE table_schema = 'garage_private'
  AND table_name = 'billing_subscriptions'
  AND column_name = 'past_due_since';

ROLLBACK;
```

Jeśli odpowiednie tabele już istnieją, sprawdź rejestr, jeden wiersz ustawień i podsumowanie kolejki w odrębnej sesji.

```sql
BEGIN READ ONLY;

SELECT version
FROM supabase_migrations.schema_migrations
WHERE version IN ('20261203120000','20261203130000','20261203140000')
ORDER BY version;

SELECT billing_mode, enforcement_enabled
FROM garage_private.billing_settings
WHERE id = 1;

SELECT email_status, count(*) AS notifications, min(created_at) AS oldest
FROM public.fleet_notifications
WHERE email_status IN ('pending','sending','failed')
GROUP BY email_status
ORDER BY email_status;

ROLLBACK;
```

Podsumowanie kolejki obejmuje pozycje w danych statusach. Do bramki live porównaj też agregat z pełnymi warunkami kwalifikacji w SQL migracji, bez wywołania funkcji `claim`. W panelu Cron sprawdź nazwę zadania, status, strefę i harmonogram, bez kopiowania skonfigurowanej komendy lub nagłówków. W Supabase i Resend zapisuj tylko wersje, statusy i dozwolone identyfikatory testowe. Odczyt Stripe Live zaczyna się dopiero po zgodzie obejmującej konto docelowe.

[GitHub CLI — lista uruchomień](https://cli.github.com/manual/gh_run_list) · [Supabase CLI — lista funkcji](https://supabase.com/docs/reference/cli/supabase-functions-list)

