# Odzyskanie dostępu właściciela Fleet po utracie obu urządzeń

## Zgłoszenie i weryfikacja

Właściciel zgłasza utratę urządzeń na publikowany adres pomocy Flotaryx. Może podać nazwę firmy i adres konta. Obsługa nigdy nie prosi o hasło, kod TOTP, klucz konfiguracji ani link resetujący.

1. Załóż sprawę i zapisz identyfikator firmy i konta odczytane z właściwego środowiska. Zweryfikuj członkostwo właściciela oraz inne firmy, w których działa to samo konto, ponieważ drugi składnik jest przypisany do konta.
2. Potwierdź tożsamość i prawo do działania za firmę przez wcześniej zarejestrowany niezależny kanał lub uzgodnioną procedurę weryfikacji firmy. Sama wiadomość z adresu konta nie dopuszcza resetu. Przekaż sprawę do ręcznej weryfikacji, jeśli brak wiarygodnego potwierdzenia.
3. Zapisz w prywatnej sprawie wykonawcę, źródło potwierdzenia bez kopiowania dokumentów, identyfikatory środowiska i konta oraz wynik operacji. Powiadom wcześniej potwierdzony kontakt, że reset dotyczy całego konta.

## Reset przez uprawnionego operatora

1. W uprawnionym kliencie administracyjnym Supabase odczytaj składniki użytkownika. Usuń tylko zgłoszone jako utracone po sprawdzeniu identyfikatorów. Użyj interfejsu administracyjnego Auth, który przy usunięciu zweryfikowanego składnika odbiera powiązanym sesjom poziom MFA lub je unieważnia. Po każdej próbie odczytaj stan ponownie, aby rozróżnić wykonany reset od przerwanej operacji. [Supabase Auth Admin](https://supabase.com/docs/reference/javascript/auth-admin-deletefactor)
2. Przy podejrzeniu przejęcia konta zastosuj procedurę incydentową. Wydany token dostępu może pozostać ważny do końca swojego czasu życia, nawet po unieważnieniu sesji. Nie traktuj samego resetu składnika jako natychmiastowego odwołania każdego tokenu dostępu. [Sesje Supabase Auth](https://supabase.com/docs/guides/auth/sessions)
3. Poproś właściciela o świeże logowanie i skonfigurowanie nowego składnika w Fleet. Sesja z samym hasłem może rozpocząć konfigurację. Dane Fleet chronione przez MFA stają się dostępne dopiero po potwierdzeniu nowego kodu.
4. Potwierdź z właścicielem odzyskanie dostępu i odnotuj wynik. Zaleć ponowną konfigurację zapasowego składnika na innym urządzeniu.

## Odbiór techniczny

Automatyczny test korzysta z osobnej instancji Supabase i fikcyjnego konta, które ma dwa składniki TOTP. Po resecie sprawdza, czy odświeżenie starej sesji jest odrzucone albo zwraca sesję bez dostępu do chronionych danych Fleet. Test sprawdza również blokadę dostępu po zalogowaniu hasłem oraz powrót uprawnień dla tego samego konta i tej samej floty po weryfikacji nowego TOTP. Potwierdzanie tożsamości przez obsługę jest kontrolą operacyjną poza tym testem.
