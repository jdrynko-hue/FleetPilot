# Odtworzenie kopii prywatnego Flotaryx QA

## Stan na 3 grudnia 2026

Odtworzenie bazy syntetycznej w GitHub Actions zachowało dziennik Fleet, blokadę retencji, uprawnienia, bramkę MFA oraz scenariusze Garage i Booking. Skrypt przywraca kopię do osobnej bazy w tym samym jednorazowym środowisku i pomija rozszerzenie `pg_cron` wraz z jego schematem. [Skrypt próby](../tests/database_restore/rehearse.sh) · [Dowód z CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/46990596762/job/143856208309)

Wariant `market-security` porównuje przed i po odtworzeniu powiązanie syntetycznego właściciela, jego zweryfikowanego TOTP i rzeczywistego wpisu audytu. Sprawdza obecność zapisanej danej uwierzytelniającej hasła. Dowód obejmuje rekordy bazy. Logowanie do odtworzonej instancji wymaga osobnego uruchomienia usługi Auth na bazie docelowej.

Odbiór bieżącej kopii hostowanego QA pozostaje otwarty. Panel kopii wymagał zalogowania. Dostępność i czas utworzenia fizycznej kopii, identyfikator odtworzonego projektu i czas odtworzenia nie są potwierdzone.

## Próba na kopii hostowanej

1. W panelu kopii prywatnego projektu QA odczytaj datę kopii i potwierdź jej zakres. Próba może użyć wyłącznie kopii z syntetycznymi danymi i kontami oraz osobnego, autoryzowanego projektu QA. Jeśli zakres kopii obejmuje rzeczywiste konta lub pozostaje nieustalony, zapisz blokadę odbioru i zachowaj wyniki odtworzenia izolowanego.
2. Przy odtworzeniu do nowego projektu Supabase przenosi całą bazę, konta Auth i klucz szyfrowania Vault. Zadania z rozszerzeń mogą ruszyć po zakończeniu operacji, dlatego sprawdź zakres aktywnych zadań i integracji przed rozpoczęciem odtworzenia. Ta ścieżka wymaga dostępnej fizycznej kopii. [Dokumentacja Supabase](https://supabase.com/docs/guides/platform/clone-project)
3. Po odtworzeniu sprawdź logowanie syntetycznego użytkownika, dostęp do jego floty i brak widoczności obcej floty. Potwierdź dokładnie jeden wpis po syntetycznej zmianie statusu usterki, odczyt historii według ról oraz stan blokady retencji. Zapisz, czy źródłowa konfiguracja wymusza MFA. Weryfikację plików wykonaj osobno, ponieważ fizyczna kopia bazy przenosi metadane Storage, a same pliki oraz ustawienia Auth wymagają odrębnego odbioru. [Zakres odtworzenia](https://supabase.com/docs/guides/platform/clone-project)
4. Zapisz czas UTC kopii, początek i koniec odtworzenia, referencję celu QA, wyniki kontroli i ewentualne odstępstwa. Dowód z odtworzenia zapisuj bez archiwum, danych Auth i sekretów.

## Odczyt dziennego zadania retencji

3 grudnia 2026 w prywatnym projekcie QA potwierdzono planowy przebieg zadania `flotaryx_fleet_audit_retention_daily`. Odczyt `cron.job_run_details` zwrócił `jobid=1`, `runid=1` i status `succeeded`. Początek `03:35:00.520247 GMT`, koniec `03:35:00.601422 GMT`, czas `0,081175 s`. Harmonogram `35 3 * * *` pozostawał aktywny w strefie GMT. Wynik pochodzi z odczytu metadanych.

Po planowanym przebiegu porównaj identyfikator aktywnego zadania z jego metadanymi wykonania w tym samym projekcie. Status `succeeded` wraz z czasem rozpoczęcia odpowiadającym planowanemu terminowi potwierdza wykonanie. Brak wiersza albo inny status pozostawia wykonanie niepotwierdzone.

```sql
SELECT j.jobid, j.active, j.schedule,
       current_setting('cron.timezone', true) AS cron_timezone,
       d.status, d.start_time, d.end_time
FROM cron.job AS j
LEFT JOIN cron.job_run_details AS d
  ON d.jobid = j.jobid
 AND d.start_time >= now() - interval '36 hours'
WHERE j.jobname = 'flotaryx_fleet_audit_retention_daily'
ORDER BY d.start_time DESC NULLS LAST
LIMIT 5;
```

[Migracja harmonogramu QA](../supabase/security_staging/fleet_audit_retention_schedule.sql)
