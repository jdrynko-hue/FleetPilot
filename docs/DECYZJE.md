# Decyzje techniczne

## 2026-12-01 · Etap 0

- Rejestr kraju oddzielony od języka, waluty wyświetlania i waluty obecnego Checkout. To pozwala testować wszystkie 12 rynków równolegle bez zmiany Stripe.
- Dane źródłowe rynku zasilają Flutter oraz powtarzalną migawkę SQL. Katalog i dane demonstracyjne nie są kontami klientów ani cennikiem. Weryfikacja danych referencyjnych ułatwia wykrycie zmian przed uruchomieniem kraju.
- Daty o skutkach prawnych i stawki dla konkretnej transakcji nie wynikają automatycznie z domyślnego rynku. Brak zatwierdzenia oznacza ręczny termin i zamkniętą bramkę live.
- Lokalne odtworzenie opiera się na przetestowanej sekwencji połączonego środowiska Fleet–Garage z GitHub Actions. Skrypt uruchamia nowy, odłączony projekt Supabase. Historyczny reset Fleet może działać tylko w takim projekcie.
- Hostowane QA jest prywatnym stagingiem. Etap 0 wprowadza tam rejestr i dowód jego zawartości. Publikacja wszystkich funkcji aplikacji na staging następuje po Etapach 1–7. Nie używamy prywatnego projektu QA jako kopii do zastąpienia produkcji.

## 2026-12-01 · Etap 1

- Kontrola CI sprawdza stan RLS w katalogu PostgreSQL po odtworzeniu migracji Fleet, Garage, Booking i rynków. Obejmuje tabele zwykłe i partycjonowane w schematach aplikacji. Negatywna próba CI tworzy syntetyczną tabelę i wyłącza RLS na tabeli demonstracyjnej w wycofywanej transakcji.
- Kontrola katalogu uzupełnia testy polityk i autoryzacji RPC. Migracja wpływająca na schemat stagingu musi znaleźć się na liście odtwarzania, by kontrola objęła jej efekt. Schematy zarządzane przez Supabase mają osobne kontrole i pozostają poza tym zapytaniem.
- Dziennik zmiany statusu usterki z PR #273 jest częścią odtwarzania lokalnego. Zakres dziennika, macierz wszystkich ról i odtworzenie aktualnej kopii hostowanego QA nadal wymagają oddzielnych dowodów.
- Zmiana istniejącej roli Fleet zapisuje zdarzenie w tej samej transakcji co aktualizacja członkostwa. Właściciel i administrator odczytują zdarzenia swojej firmy. Dziennik używa identyfikatorów kont i kodów ról. Rejestracja zaproszeń, usunięcia członków oraz retencja wymagają osobnego pokrycia.

## 2026-12-02 · Etap 1

- Zaproszenia oraz dodanie i usunięcie członka Fleet mają osobny dziennik, odczytywany przez właściciela i administratora danej firmy. Wpis dotyczy zmiany zapisanej w bazie. Używa wewnętrznego identyfikatora zaproszenia lub konta, bez adresu e-mail i kodu zaproszenia.
- Dziennik obejmuje operacje od instalacji. Upływ terminu zaproszenia to osobne zdarzenie dopiero po zapisaniu statusu `expired`. Usunięcie firmy usuwa jej dziennik wraz z pozostałymi zależnymi danymi. Retencja i widok tych zdarzeń pozostają do ustalenia.
- Macierz Fleet używa dwóch fikcyjnych firm oraz siedmiu kont. Sprawdza faktyczne odczyty rekordów i zapisy pojazdów pod rolą klienta, dostęp do listy członków i zaproszeń przez RPC oraz widoczność historii usterek i członkostwa. Zakres obejmuje istniejące role Fleet. Pokrycie pozostałych tabel i operacji, rola księgowego oraz właścicielskie MFA wymagają dalszych zmian.
- Właściciel wyłączył rolę księgowego z zakresu Etapu 1.
- Wymóg drugiego składnika Fleet jest przypisany do roli właściciela w konkretnej firmie. Odczyt podstawowego członkostwa umożliwia rozpoczęcie konfiguracji MFA. Kontrola PostgreSQL obejmuje zasoby i RPC korzystające z `has_company_role`, w tym uprawnienia do plików Fleet oraz operacji Fleet–Garage w odtwarzanym schemacie. Ścieżki Edge Functions, odzyskiwanie dostępu i odbiór hostowanego Auth wymagają osobnego sprawdzenia przed uruchomieniem na stagingu.
- Widok „Firma → Dziennik audytu” łączy trzy istniejące dzienniki przez odczytowy RPC oparty na RLS tabel źródłowych. Właściciel po MFA i administrator widzą zdarzenia swojej firmy, a manager historię statusów usterek. Aplikacja pobiera starsze zdarzenia za pomocą kursora, bez pobierania adresów e-mail lub kodów zaproszeń. Do uruchomienia widoku służy flaga buildu `FLOTARYX_FLEET_AUDIT` po zainstalowaniu migracji odczytu. Okres przechowywania pozostaje osobną decyzją, a migracja widoku nie usuwa wpisów.
- Zatwierdzona retencja dziennika Fleet wynosi 12 miesięcy od czasu zdarzenia, według kalendarza UTC. Zadanie dzienne obejmuje wyłącznie trzy tabele audytu. Operator może zachować wskazany wpis przez `fleet_audit_private.place_hold`, podając firmę, źródło, ID wpisu i identyfikator sprawy. Po zamknięciu sprawy operator usuwa blokadę z `retention_holds`; kolejny przebieg stosuje zwykłą retencję. Dostęp aplikacji i klucza usługowego do operacji retencji jest odebrany. Harmonogram QA jest odrębną migracją.
- Właściciel po MFA może skonfigurować zapasowy TOTP na osobnym urządzeniu. Test odtwarza ponowne logowanie bez dostępu do głównego składnika i weryfikuje dostęp kodem zapasowym. Utrata obu urządzeń wymaga odrębnej procedury odzyskiwania.
- Przy utracie obu składników właściciel korzysta ze wsparcia operatora po niezależnej weryfikacji tożsamości. Procedura odzyskania wraz z zakresem testu jest w [instrukcji odzyskania MFA](fleet-mfa-assisted-recovery.md).
- Próba odtworzenia aktualnego schematu Etapu 1 robi kopię jednorazowej instancji i przywraca ją do osobnej bazy. Sprawdza historię Fleet, blokadę usunięcia wpisu, MFA i uprawnienia po odtworzeniu oraz zachowanie istniejących scenariuszy Garage i Booking. Kopia hostowanego QA wymaga osobnego odbioru.
