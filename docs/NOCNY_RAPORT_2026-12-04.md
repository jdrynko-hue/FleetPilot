# Flotaryx — raport nocny 2026-12-04

## 1. Podsumowanie

Ostatnia aktualizacja **00:08 GMT**. Zweryfikowano sumy SHA-256 paczki i przygotowano osobny draft na bazie commita `d387874` z PR #299. Lokalny zestaw Node po imporcie ekranu zaliczył 150 testów. Harmonogram obsługuje wznowienia co godzinę od 23:00 do 06:00.

## 2. Zadania

| Zadanie | Status | Dowód | Uwagi |
|---|---|---|---|
| Z1 Ekran zakupu | ZROBIONE I PRZETESTOWANE | [Zielony CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47223064208) | Node 150/150, Flutter lokalnie 1136 zaliczonych i 1 pominięty, ekran 27/27. Build z flagami QA wytworzony. Cały CI zaliczony. |
| Z2 Próba na schemacie produkcji | POMINIĘTE | — | Odczyt katalogu zakończony w transakcjach READ ONLY. Trwa odtworzenie na PostgreSQL 17. |
| Z3 Rekordy past_due sprzed migracji | POMINIĘTE | — | W kolejce po Z2. |
| Z4 Zrzuty ekranu | POMINIĘTE | — | W kolejce po Z3. |
| Z5 Macierz rynków | POMINIĘTE | — | W kolejce po Z4. |
| Z6 Inwentaryzacja tłumaczeń | POMINIĘTE | — | W kolejce po Z5. |
| Z7 Plan wdrożenia | POMINIĘTE | — | W kolejce po Z6. |

## 3. Błędy i odstępstwa

Automatyzacja odrzuciła częstotliwość minutową. Najbliższy wspierany harmonogram, co godzinę z ostatnim przebiegiem o 06:00, został ustawiony jako zabezpieczenie wznowienia.

Pierwszy Flutter CI zgłosił `Found 0 widgets with key [garage_billing_trial]`. Lista była wirtualizowana, a test przy 320 px oczekiwał wyrenderowania stopki bez przewinięcia. Test przewija teraz obszar do końca i wraca do przycisku planu. Lokalnie 27/27 zaliczone. [Pierwszy CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47221270313/job/144663915398)

## 4. Wyniki

Rozpakowano paczkę i potwierdzono wszystkie dziewięć wpisów manifestu. Wstępny import objął pliki ekranu, flagę, wpis menu właściciela i uruchomienie testu kontraktu w CI.

### Z1. Ekran zakupu Garage

Flutter 3.50.1 i Dart 3.14.0 z przypiętego toolchainu. Analiza zakończyła się bez błędów i ostrzeżeń, z 10 709 komunikatami w kategorii info. Po korekcie 27 testów ekranu, w tym scenariusze 320 px w 12 językach, zakończyło się powodzeniem. Cały lokalny zestaw zaliczył 1136 testów i pominął 1. Kompilacja web z flagami Garage i Ecosystem QA wygenerowała `build/web/main.dart.js`. [Ponowne CI](https://github.com/jdrynko-hue/FleetPilot/actions/runs/47222697940)

Funkcja wysyła Stripe adres `/app/?portal=garage&garage_billing=success&session_id={CHECKOUT_SESSION_ID}`. Aplikacja interpretuje `portal=garage`. Przy jednym warsztacie przechodzi do jego modułu, a potwierdzenie zakupu jest wyświetlane po wejściu w **Więcej → Subskrypcja**. Historia checkoutu nie otwiera ekranu subskrypcji automatycznie. Przy wielu warsztatach użytkownik wybiera warsztat. To sprawdzenie kodu i testu bannera, bez rzeczywistego przekierowania Stripe w nocy. [Funkcja Checkout](https://github.com/jdrynko-hue/FleetPilot/blob/d387874da0baac1e3dce7311e5269be453577809/supabase/functions/flotaryx-garage-billing/index.ts#L202)

## 5. Do decyzji właściciela

Do uzupełnienia po przygotowaniu macierzy i planu.

## 6. NIEZWERYFIKOWANE

Zadania Z2–Z7 w kolejce, status pierwszego zielonego CI podany przy Z1.

## 7. Posprzątane

Przygotowanie środowisk jednorazowych w toku.
