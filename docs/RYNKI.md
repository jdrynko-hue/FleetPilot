# Rejestr rynków Flotaryx

Źródła selektora z 1 grudnia 2026. `lib/core/localization.dart` (`supportedLanguages`), `lib/app.dart` oraz `web/index.html` (`site-language`). Oba selektory mają **PL, EN, DE, SK, CS, HU, RO, ES, FR, IT, UK, PT**. `uk` to ukraiński, `UA` to Ukraina, a `GB` to Wielka Brytania. Język użytkownika nie rozstrzyga kraju firmy ani waluty Checkout.

| Język | Główny rynek | Format regionalny | Waluta wyświetlania | Fleet Checkout według kodu | Standardowy VAT referencyjny | Telefon |
| --- | --- | --- | --- | --- | --- | --- |
| pl | Polska (PL) | pl-PL | PLN | PLN | 23% | +48 |
| en | Wielka Brytania (GB) | en-GB | GBP | GBP | 20% | +44 |
| de | Niemcy (DE) | de-DE | EUR | EUR | 19% | +49 |
| sk | Słowacja (SK) | sk-SK | EUR | EUR | 23% | +421 |
| cs | Czechy (CZ) | cs-CZ | CZK | Brak | 21% | +420 |
| hu | Węgry (HU) | hu-HU | HUF | Brak | 27% | +36 |
| ro | Rumunia (RO) | ro-RO | RON | Brak | 21% | +40 |
| es | Hiszpania (ES) | es-ES | EUR | EUR | 21% | +34 |
| fr | Francja (FR) | fr-FR | EUR | EUR | 20% | +33 |
| it | Włochy (IT) | it-IT | EUR | EUR | 22% | +39 |
| uk | Ukraina (UA) | uk-UA | UAH | Brak | 20% | +380 |
| pt | Portugalia (PT) | pt-PT | EUR | EUR | 23% (kontynent) | +351 |

Stawki są informacją o stawce standardowej, nie decyzją o naliczeniu podatku. Przypadki B2B, VAT ID, ścieżki transgraniczne i terytoria specjalne wymagają sprawdzenia przez księgowego. Źródła. [Komisja Europejska: stawki krajowe](https://europa.eu/youreurope/business/finance-and-tax/vat/vat-rules-rates/index_en.htm) · [HMRC: VAT w UK](https://www.gov.uk/vat-rates) · [Ukraina: kodeks podatkowy, art. 193](https://tax.gov.ua/nk/rozdil-v--podatok-na-dodanu-vartist/).

## Rynki rozszerzenia

Rynek główny oznacza domyślny wariant języka. Osobne rynki rozszerzenia wymagają kraju, wariantu formatu, podatku i bramek, zanim trafią do katalogu komercyjnego. Priorytet to kraje o istniejącej ścieżce EUR oraz rynki, gdzie używany jest język z selektora.

| Język | Rozszerzenia do rejestru |
| --- | --- |
| en | Irlandia, Malta, USA, Kanada, Australia, Nowa Zelandia, inne rynki anglojęzyczne |
| de | Austria, Szwajcaria, Luksemburg, Liechtenstein, Belgia |
| fr | Belgia, Luksemburg, Szwajcaria, Monako, Kanada, pozostałe rynki frankofońskie |
| es | Andora jako oddzielna decyzja językowa, pozostałe rynki hiszpańskojęzyczne w Ameryce Łacińskiej, Gwinea Równikowa |
| pt | Brazylia, Angola, Mozambik, Wyspy Zielonego Przylądka, Gwinea Bissau, Wyspy Świętego Tomasza i Książęca, Timor Wschodni |
| it | Szwajcaria, San Marino, Watykan |
| ro | Mołdawia |
| pl, sk, cs, hu, uk | Użytkownik może wybrać język niezależnie od kraju. Oddzielny wariant rynku powstaje po potwierdzeniu potrzeby i obsługi rozliczeń. |

## Formaty, dane i terminy

- Wszystkie obecne języki są LTR. Platforma ma zostawić miejsce dla RTL w kolejnych etapach. Daty i liczby korzystają z lokalizacji regionalnej wskazanej w tabeli. Czas zapisujemy w UTC, przy prezentacji stosujemy strefę użytkownika lub warsztatu zależnie od czynności.
- Adres ma ulice, numer budynku, miejscowość, kod, region i kraj jako osobne pola. Kolejność i zapis zależą od kraju. Telefon normalizujemy do E.164, a format pokazujemy zgodnie z regionem. Wszystkie konfiguracje używają litrów, GB pokazuje przebieg w milach, pozostałe rynki w kilometrach. Kwoty i stawki konfiguracji są całkowite w minor units i punktach bazowych.
- We wszystkich rynkach startuje plan dla ręcznego wpisywania terminów. Zaplanowano przegląd techniczny, OC, podatek drogowy według właściwości, licencje i tachograf dla odpowiednich klas. Nie generujemy prawnie wiążących terminów bez zweryfikowanych reguł dla danej klasy, rejestracji i użytkowania pojazdu.
- Wielka Brytania ma wskazane referencyjne DVLA Vehicle Enquiry i DVSA MOT History oraz wariant manualny. W pozostałych rynkach manual jest domyślny. Brak potwierdzonych kluczy lub umów z dostawcą nie zatrzymuje przypomnień ręcznych. Źródła do przeglądu prawnika. [MOT w UK](https://www.gov.uk/getting-an-mot) · [DVLA APIs](https://developer-portal.driver-vehicle-licensing.api.gov.uk/apis/vehicle-enquiry-service/vehicle-enquiry-service-description.html) · [DVSA MOT History](https://documentation.history.mot.api.gov.uk/) · [Dyrektywa o badaniach w UE](https://eur-lex.europa.eu/eli/dir/2014/45/oj/eng) · [Ukraina: przepisy o obowiązkowej kontroli technicznej](https://zakon.rada.gov.ua/laws/show/137-2012-%D0%BF#Text).
- Wspólne dokumenty i checklista. Polityka prywatności, regulamin z trialem 7 dni, cookies, DPA, bezpieczeństwo i status. Treści prawne mają status szablonu do przeglądu prawnika. Ustawienia KSeF, SDI oraz pozostałych rynków weryfikuje księgowy.
- Dla **każdego** z 12 rynków sprawdza się komplet tłumaczeń, zielone E2E, ceny i waluty, VAT, zatwierdzenie dokumentów, działający adapter lub manual, e-fakturowanie albo potwierdzenie braku obowiązku, regresję płatności, SEO/hreflang i zgodę właściciela na Stripe Live. Do tego czasu obowiązuje status staging bez włączania rynków na produkcji.

Formaty planowane jako konfiguracja rynkowa od Etapu 0. Ich kompleksowe wykorzystanie w formularzach, powiadomieniach i dokumentach weryfikuje Etap 2 i Etap 7.

Plik [assets/markets.json](../assets/markets.json) jest źródłem początkowej konfiguracji. Flutter odczytuje go przez `MarketRegistry`. `python3 -B tools/generate_market_registry.py --check` sprawdza zgodność selektorów oraz wygenerowanych migracji. Po zastosowaniu tej migawki w QA kolejne zmiany danych dostają oddzielną migrację addytywną. Przyszłe rozszerzenia wskazują kolejną pozycję dla istniejącego języka albo nową lokalizację, bez zmiany klienta rejestru.

Referencja prawna w konfiguracji przechowuje 36/12 miesięcy jako zwykły przypadek MOT GB i 48/24 jako minimum dyrektywy UE dla M1/N1. To dane do przeglądu, z wyłączonym automatycznym wyznaczaniem terminów. Częstotliwość krajową oraz wyjątki klas pojazdów trzeba potwierdzić osobno. [Art. 5 dyrektywy 2014/45/UE](https://eur-lex.europa.eu/legal-content/EN/TXT/?uri=CELEX%3A02014L0045-20191120).
