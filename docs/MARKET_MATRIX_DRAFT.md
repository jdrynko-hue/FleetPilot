# Macierz rynków Flotaryx — szkic do zatwierdzenia

Stan kodu z gałęzi `claude/garage-subscription-screen` na 4 grudnia 2026. Zakres obejmuje Wielką Brytanię, 27 państw UE i Ukrainę. W dostępnym repozytorium i dwóch przekazanych eksportach z 3 grudnia brak `E_Rynki_i_sprzedawca/markets.tsv` i `DECYZJE.md`. Formalną listę zgód na sprzedaż i dane sprzedawcy oznaczono **NIEZWERYFIKOWANE**.

- **Język UI** oznacza dostępny język bazowy użyteczny na danym rynku. `en` jest językiem zastępczym, gdy brak lokalnego. Poszczególne teksty spoza wspólnej tabeli opisuje inwentaryzacja Z6.
- **Stripe Checkout** podaje w kolejności obsługę waluty płatności kartą według dokumentacji Stripe oraz mapowanie Flotaryx. Dostępność cen i metod płatności na konkretnym koncie i w Stripe Live jest **NIEZWERYFIKOWANA**.
- **Lista Fleet** oznacza `supportedFleetCountries` w kodzie, zgodną z funkcją Checkout i RPC tworzenia floty. Kolumna pokazuje ten sam krajowy kontekst dla wszystkich modułów. Zgoda handlowa wymaga decyzji właściciela.
- **Gotowe** oznacza mapowanie w kodzie i co najmniej jeden podstawowy język w UI. **Brak** oznacza wykrytą lukę w walucie lub lokalnym UI. **Do decyzji** oznacza, że potrzebna jest decyzja o zasięgu Booking oraz weryfikacja katalogu. Każdy rynek pozostaje do zatwierdzenia handlowego.

| Kraj | Moduł | Język UI | Waluta rozliczeń | Stripe Checkout / Flotaryx | Lista Fleet | Status | Uwagi |
|---|---|---|---|---|---|---|---|
| Wielka Brytania (GB) | Fleet | en | GBP | tak / w kodzie | tak | gotowe | — |
| Wielka Brytania (GB) | Garage | en | GBP | tak / w kodzie | tak | gotowe | — |
| Wielka Brytania (GB) | Booking | en | — | nie dotyczy | tak | do decyzji | katalog pilota LU1–LU7 |
| Polska (PL) | Fleet | pl | PLN | tak / w kodzie | tak | gotowe | — |
| Polska (PL) | Garage | pl | PLN | tak / w kodzie | tak | gotowe | — |
| Polska (PL) | Booking | pl | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Austria (AT) | Fleet | de | EUR | tak / w kodzie | tak | gotowe | — |
| Austria (AT) | Garage | de | EUR | tak / w kodzie | tak | gotowe | — |
| Austria (AT) | Booking | de | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Belgia (BE) | Fleet | fr, de | EUR | tak / w kodzie | tak | gotowe | brak niderlandzkiego |
| Belgia (BE) | Garage | fr, de | EUR | tak / w kodzie | tak | gotowe | brak niderlandzkiego |
| Belgia (BE) | Booking | fr, de | — | nie dotyczy | tak | do decyzji | brak niderlandzkiego, brak dowodu pokrycia adresów |
| Bułgaria (BG) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI bg |
| Bułgaria (BG) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI bg |
| Bułgaria (BG) | Booking | en | — | nie dotyczy | tak | brak | brak UI bg, brak dowodu pokrycia adresów |
| Chorwacja (HR) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI hr |
| Chorwacja (HR) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI hr |
| Chorwacja (HR) | Booking | en | — | nie dotyczy | tak | brak | brak UI hr, brak dowodu pokrycia adresów |
| Cypr (CY) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI el i tr |
| Cypr (CY) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI el i tr |
| Cypr (CY) | Booking | en | — | nie dotyczy | tak | brak | brak UI el i tr, brak dowodu pokrycia adresów |
| Czechy (CZ) | Fleet | cs | — (CZK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Czechy (CZ) | Garage | cs | — (CZK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Czechy (CZ) | Booking | cs | — | nie dotyczy | nie | do decyzji | brak dowodu pokrycia adresów |
| Dania (DK) | Fleet | en | — (DKK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout, brak UI da |
| Dania (DK) | Garage | en | — (DKK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout, brak UI da |
| Dania (DK) | Booking | en | — | nie dotyczy | nie | brak | brak UI da, brak dowodu pokrycia adresów |
| Estonia (EE) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI et |
| Estonia (EE) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI et |
| Estonia (EE) | Booking | en | — | nie dotyczy | tak | brak | brak UI et, brak dowodu pokrycia adresów |
| Finlandia (FI) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI fi i sv |
| Finlandia (FI) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI fi i sv |
| Finlandia (FI) | Booking | en | — | nie dotyczy | tak | brak | brak UI fi i sv, brak dowodu pokrycia adresów |
| Francja (FR) | Fleet | fr | EUR | tak / w kodzie | tak | gotowe | — |
| Francja (FR) | Garage | fr | EUR | tak / w kodzie | tak | gotowe | — |
| Francja (FR) | Booking | fr | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Niemcy (DE) | Fleet | de | EUR | tak / w kodzie | tak | gotowe | — |
| Niemcy (DE) | Garage | de | EUR | tak / w kodzie | tak | gotowe | — |
| Niemcy (DE) | Booking | de | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Grecja (GR) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI el |
| Grecja (GR) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI el |
| Grecja (GR) | Booking | en | — | nie dotyczy | tak | brak | brak UI el, brak dowodu pokrycia adresów |
| Węgry (HU) | Fleet | hu | — (HUF do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Węgry (HU) | Garage | hu | — (HUF do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Węgry (HU) | Booking | hu | — | nie dotyczy | nie | do decyzji | brak dowodu pokrycia adresów |
| Irlandia (IE) | Fleet | en | EUR | tak / w kodzie | tak | gotowe | brak irlandzkiego |
| Irlandia (IE) | Garage | en | EUR | tak / w kodzie | tak | gotowe | brak irlandzkiego |
| Irlandia (IE) | Booking | en | — | nie dotyczy | tak | do decyzji | brak irlandzkiego, brak dowodu pokrycia adresów |
| Włochy (IT) | Fleet | it | EUR | tak / w kodzie | tak | gotowe | — |
| Włochy (IT) | Garage | it | EUR | tak / w kodzie | tak | gotowe | — |
| Włochy (IT) | Booking | it | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Łotwa (LV) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI lv |
| Łotwa (LV) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI lv |
| Łotwa (LV) | Booking | en | — | nie dotyczy | tak | brak | brak UI lv, brak dowodu pokrycia adresów |
| Litwa (LT) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI lt |
| Litwa (LT) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI lt |
| Litwa (LT) | Booking | en | — | nie dotyczy | tak | brak | brak UI lt, brak dowodu pokrycia adresów |
| Luksemburg (LU) | Fleet | fr, de | EUR | tak / w kodzie | tak | gotowe | brak luksemburskiego |
| Luksemburg (LU) | Garage | fr, de | EUR | tak / w kodzie | tak | gotowe | brak luksemburskiego |
| Luksemburg (LU) | Booking | fr, de | — | nie dotyczy | tak | do decyzji | brak luksemburskiego, brak dowodu pokrycia adresów |
| Malta (MT) | Fleet | en | EUR | tak / w kodzie | tak | gotowe | brak maltańskiego |
| Malta (MT) | Garage | en | EUR | tak / w kodzie | tak | gotowe | brak maltańskiego |
| Malta (MT) | Booking | en | — | nie dotyczy | tak | do decyzji | brak maltańskiego, brak dowodu pokrycia adresów |
| Niderlandy (NL) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI nl |
| Niderlandy (NL) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI nl |
| Niderlandy (NL) | Booking | en | — | nie dotyczy | tak | brak | brak UI nl, brak dowodu pokrycia adresów |
| Portugalia (PT) | Fleet | pt | EUR | tak / w kodzie | tak | gotowe | — |
| Portugalia (PT) | Garage | pt | EUR | tak / w kodzie | tak | gotowe | — |
| Portugalia (PT) | Booking | pt | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Rumunia (RO) | Fleet | ro | — (RON do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Rumunia (RO) | Garage | ro | — (RON do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Rumunia (RO) | Booking | ro | — | nie dotyczy | nie | do decyzji | brak dowodu pokrycia adresów |
| Słowacja (SK) | Fleet | sk | EUR | tak / w kodzie | tak | gotowe | — |
| Słowacja (SK) | Garage | sk | EUR | tak / w kodzie | tak | gotowe | — |
| Słowacja (SK) | Booking | sk | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Słowenia (SI) | Fleet | en | EUR | tak / w kodzie | tak | brak | brak UI sl |
| Słowenia (SI) | Garage | en | EUR | tak / w kodzie | tak | brak | brak UI sl |
| Słowenia (SI) | Booking | en | — | nie dotyczy | tak | brak | brak UI sl, brak dowodu pokrycia adresów |
| Hiszpania (ES) | Fleet | es | EUR | tak / w kodzie | tak | gotowe | — |
| Hiszpania (ES) | Garage | es | EUR | tak / w kodzie | tak | gotowe | — |
| Hiszpania (ES) | Booking | es | — | nie dotyczy | tak | do decyzji | brak dowodu pokrycia adresów |
| Szwecja (SE) | Fleet | en | — (SEK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout, brak UI sv |
| Szwecja (SE) | Garage | en | — (SEK do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout, brak UI sv |
| Szwecja (SE) | Booking | en | — | nie dotyczy | nie | brak | brak UI sv, brak dowodu pokrycia adresów |
| Ukraina (UA) | Fleet | uk | — (UAH do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Ukraina (UA) | Garage | uk | — (UAH do decyzji) | tak / brak mapowania | nie | brak | brak przypisania waluty Checkout |
| Ukraina (UA) | Booking | uk | — | nie dotyczy | nie | do decyzji | brak dowodu pokrycia adresów |

CZ, HU, RO i UA mają wpisy językowe `cs`, `hu`, `ro` i `uk`, ale kod Fleet i Garage zwraca brak obsługiwanej waluty dla tych krajów. CZK, HUF, RON i UAH istnieją w ofercie Stripe dla płatności kartą. W LT rozliczenia Fleet i Garage są mapowane na EUR, a w UI nie ma języka `lt`. Podobnie DK i SE są poza listą rynków w kodzie, z walutami DKK i SEK dostępnymi u Stripe.

Booking przyjmuje zgłoszenie wizyty bez płatności w sprawdzonym repozytorium. Kod propozycji katalogu obejmuje okręgi LU1–LU7 w Wielkiej Brytanii. Zasięg produkcyjny i gotowość katalogów w pozostałych krajach są **NIEZWERYFIKOWANE**. [Przepływ Booking](../lib/garage/consumer_booking_repository.dart#L411) · [SQL katalogu pilota](../supabase/garage_staging/proposals/booking_directory.sql)

Do decyzji właściciela pozostają sprzedawca, kraje startowe, zakres Booking, podatki, języki dokumentów prawnych oraz dostępność cen i metod płatności dla zatwierdzonych krajów. [Kod Fleet](../lib/auth/billing_markets.dart) · [Checkout Fleet](../supabase/functions/flotaryx-create-checkout/index.ts) · [RPC tworzenia floty](../supabase/migrations/20261012_enforce_supported_fleet_billing_markets.sql) · [Mapowanie Garage](../supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql#L140) · [Języki aplikacji](../lib/core/localization.dart#L7) · [Stripe — waluty](https://docs.stripe.com/currencies#presentment-currencies) · [Stripe — ceny w Checkout](https://docs.stripe.com/payments/checkout/localize-prices)

