# Inwentaryzacja tekstów spoza tabel 12 języków

Skan `node tools/i18n_inventory.mjs .` wskazał **17 plików**. Wykrył **166 dopasowań pl/en w całym skanie**, w tym **156 w pięciu ekranach** poniżej. Osobno wykrył **11 literałów** w `Text(...)`. Dopasowania skanu wymagają ręcznej weryfikacji.

| Plik | pl/en helper | literały Text() | używa tabel tr/GarageUiText |
|---|---:|---:|:--:|
| `lib/company/billing_screen.dart` | 52 | 0 | tak |
| `lib/company/business_review_console_screen.dart` | 45 | 0 | nie |
| `lib/company/manager_control_panel.dart` | 33 | 0 | tak |
| `lib/company/company_screen.dart` | 13 | 0 | tak |
| `lib/garage/staff_invitation_screen.dart` | 13 | 0 | nie |
| `lib/shell/fleet_app_bar.dart` | 2 | 1 | tak |
| `lib/auth/create_company_screen.dart` | 2 | 0 | tak |
| `lib/drivers/driver_home_screen.dart` | 1 | 3 | tak |
| `lib/garage/repair_requests_screen.dart` | 2 | 0 | tak |
| `lib/shell/fleet_shell.dart` | 1 | 1 | tak |
| `lib/company/vehicle_change_requests_screen.dart` | 1 | 0 | nie |
| `lib/garage/bridge_connections_screen.dart` | 1 | 0 | nie |
| `lib/garage/garage_shell.dart` | 0 | 2 | tak |
| `lib/app.dart` | 0 | 1 | nie |
| `lib/auth/login_screen.dart` | 0 | 1 | tak |
| `lib/ecosystem/ecosystem_gate.dart` | 0 | 1 | tak |
| `lib/garage/mechanic_work_screen.dart` | 0 | 1 | tak |

## Weryfikacja pięciu ekranów

Warunki językowe i wywołania helperów sprawdzono na drzewie składni Dart, z ręcznym przeglądem statusów i błędów. Przy innym ustawieniu niż pl/en teksty poniżej są wyświetlane po angielsku, jeśli użytkownik wejdzie w dany stan lub widok. Nawiasy klamrowe wskazują zmienną w komunikacie. Lista obejmuje stałe komunikaty, etykiety, podpowiedzi i tytuły. Szczegóły zwracane przez usługi zewnętrzne są poza oszacowaniem.

| Plik | Dopasowania pl/en w skanie | Ręcznie zweryfikowane miejsca z treścią EN |
|---|---:|---:|
| [`billing_screen.dart`](../lib/company/billing_screen.dart) | 52 | 62 |
| [`business_review_console_screen.dart`](../lib/company/business_review_console_screen.dart) | 45 | 45 |
| [`manager_control_panel.dart`](../lib/company/manager_control_panel.dart) | 33 | 32 |
| [`company_screen.dart`](../lib/company/company_screen.dart) | 13 | 13 |
| [`staff_invitation_screen.dart`](../lib/garage/staff_invitation_screen.dart) | 13 | 14 |
| **Suma pięciu ekranów** | **156** | **166** |

Ręczny przegląd liczy również osobne teksty w gałęziach warunkowych i komunikaty poza helperami. Odrzuca dopasowania bez osobnej treści widocznej dla użytkownika. Potwierdzone **166 wystąpień** odpowiada **161 różnym tekstom EN**, w tym czterem błędom bez helpera na ekranie subskrypcji. Sześć wspólnych kluczy dostępnych we wszystkich 12 językach to `refresh`, `cancel`, `driver`, `role`, `status` i `country`. Szacunek to **150–160 nowych kluczy × 10 języków = 1500–1600 tłumaczeń**. Wynik zależy od dalszego użycia wspólnych kluczy oraz decyzji o obsłudze statusów i błędów backendu. Dziesięć języków to de, sk, cs, hu, ro, es, fr, it, uk, pt. [Słowniki](../lib/core/localization.dart)

### billing_screen.dart

- `Cannot determine existing Stripe subscription environment` [kod](../lib/company/billing_screen.dart#L105)
- `Existing subscription price has an unknown Stripe environment` [kod](../lib/company/billing_screen.dart#L116)
- `Invalid billing response` [kod](../lib/company/billing_screen.dart#L204)
- `Invalid Stripe URL` [kod](../lib/company/billing_screen.dart#L218)
- `Cannot open Stripe` [kod](../lib/company/billing_screen.dart#L225)
- `Cannot prepare payment` [kod](../lib/company/billing_screen.dart#L258)
- `Back` [kod](../lib/company/billing_screen.dart#L278)
- `Confirm` [kod](../lib/company/billing_screen.dart#L282)
- `Invalid renewal response` [kod](../lib/company/billing_screen.dart#L311)
- `Request accepted by Stripe` [kod](../lib/company/billing_screen.dart#L335)
- `Invoices and receipts` [kod](../lib/company/billing_screen.dart#L366)
- `No invoices yet` [kod](../lib/company/billing_screen.dart#L373)
- `Subscriptions` [kod](../lib/company/billing_screen.dart#L429)
- `Refresh` [kod](../lib/company/billing_screen.dart#L433)
- `Billing is not available in your company country yet.` [kod](../lib/company/billing_screen.dart#L457)
- `LIVE — Real payments` [kod](../lib/company/billing_screen.dart#L514)
- `SANDBOX — NO REAL CHARGES` [kod](../lib/company/billing_screen.dart#L515)
- `Currency:` [kod](../lib/company/billing_screen.dart#L531)
- `Active vehicles:` [kod](../lib/company/billing_screen.dart#L534)
- `Subscription status:` [kod](../lib/company/billing_screen.dart#L537)
- `Your trial ends on {date}. Refresh this screen after it ends.` [kod](../lib/company/billing_screen.dart#L543)
- `Your trial ended on {date}.` [kod](../lib/company/billing_screen.dart#L547)
- `The trial end date is unavailable. Refresh this screen before trying Checkout.` [kod](../lib/company/billing_screen.dart#L551)
- `The first charge happens when you complete Checkout after the trial ends.` [kod](../lib/company/billing_screen.dart#L557)
- `Cancellation scheduled at period end.` [kod](../lib/company/billing_screen.dart#L564)
- `Period ends:` [kod](../lib/company/billing_screen.dart#L571)
- `Payment overdue` [kod](../lib/company/billing_screen.dart#L582)
- `Update your payment method to resolve the outstanding payment before changing plans.` [kod](../lib/company/billing_screen.dart#L584)
- `Subscription inactive` [kod](../lib/company/billing_screen.dart#L596)
- `The current subscription cannot be changed here. Contact support if you need to restart billing.` [kod](../lib/company/billing_screen.dart#L598)
- `Subscription ended` [kod](../lib/company/billing_screen.dart#L609)
- `You can select a plan and restart your subscription in Stripe Sandbox.` [kod](../lib/company/billing_screen.dart#L610)
- `Manage subscription` [kod](../lib/company/billing_screen.dart#L618)
- `Invoices` [kod](../lib/company/billing_screen.dart#L630)
- `Payment details` [kod](../lib/company/billing_screen.dart#L635)
- `Cancel renewal?` [kod](../lib/company/billing_screen.dart#L643)
- `Subscription remains active until the end of the paid period.` [kod](../lib/company/billing_screen.dart#L647)
- `Cancel renewal` [kod](../lib/company/billing_screen.dart#L653)
- `Resume renewal` [kod](../lib/company/billing_screen.dart#L659)
- `Change your plan` [kod](../lib/company/billing_screen.dart#L667)
- `Choose a plan` [kod](../lib/company/billing_screen.dart#L667)
- `Monthly` [kod](../lib/company/billing_screen.dart#L693)
- `Yearly` [kod](../lib/company/billing_screen.dart#L697)
- `Vehicles included in the plan price:` [kod](../lib/company/billing_screen.dart#L715)
- `Maximum vehicles in this plan:` [kod](../lib/company/billing_screen.dart#L718)
- `Additional vehicle:` [kod](../lib/company/billing_screen.dart#L722)
- `Billable vehicles` [kod](../lib/company/billing_screen.dart#L728)
- `This plan cannot cover the selected fleet size.` [kod](../lib/company/billing_screen.dart#L751)
- `per month, excluding tax` [kod](../lib/company/billing_screen.dart#L766)
- `per year, excluding tax` [kod](../lib/company/billing_screen.dart#L770)
- `My business is registered for VAT` [kod](../lib/company/billing_screen.dart#L793)
- `Select only if you have a VAT registration number. Businesses without VAT registration can also subscribe. Use your legal business name as the billing name.` [kod](../lib/company/billing_screen.dart#L797)
- `Confirm plan change` [kod](../lib/company/billing_screen.dart#L819)
- `Stripe may add a proportional charge or credit to your next invoice. New price: {price} before tax.` [kod](../lib/company/billing_screen.dart#L823)
- `Updating...` [kod](../lib/company/billing_screen.dart#L831)
- `Change subscription` [kod](../lib/company/billing_screen.dart#L832)
- `Preparing...` [kod](../lib/company/billing_screen.dart#L848)
- `Restart test subscription` [kod](../lib/company/billing_screen.dart#L850)
- `Open secure checkout` [kod](../lib/company/billing_screen.dart#L852)
- `Open test checkout` [kod](../lib/company/billing_screen.dart#L856)
- `Production subscriptions. GPS not included. Taxes may apply.` [kod](../lib/company/billing_screen.dart#L864)
- `Test environment only. GPS not included. Price changes can be prorated.` [kod](../lib/company/billing_screen.dart#L865)

Użytkownik widzi również surowy status subskrypcji i faktury oraz komunikaty błędów backendu. Starter, Pro i Business są wyświetlanymi nazwami planów. Waluty, kwoty, numer faktury i nazwa firmy są danymi.

### business_review_console_screen.dart

- `Pending` [kod](../lib/company/business_review_console_screen.dart#L48)
- `Needs information` [kod](../lib/company/business_review_console_screen.dart#L50)
- `Verified` [kod](../lib/company/business_review_console_screen.dart#L52)
- `Rejected` [kod](../lib/company/business_review_console_screen.dart#L54)
- `Not supplied` [kod](../lib/company/business_review_console_screen.dart#L62)
- `Approve verified business` [kod](../lib/company/business_review_console_screen.dart#L91)
- `Request more information` [kod](../lib/company/business_review_console_screen.dart#L96)
- `Reject submission` [kod](../lib/company/business_review_console_screen.dart#L97)
- `Approve only after independently checking documents or an official registry. A VAT number is optional.` [kod](../lib/company/business_review_console_screen.dart#L110)
- `Verification method` [kod](../lib/company/business_review_console_screen.dart#L120)
- `Business registry` [kod](../lib/company/business_review_console_screen.dart#L129)
- `VAT registry` [kod](../lib/company/business_review_console_screen.dart#L134)
- `Other documents` [kod](../lib/company/business_review_console_screen.dart#L139)
- `Checked source / reference` [kod](../lib/company/business_review_console_screen.dart#L155)
- `Required: at least 6 characters` [kod](../lib/company/business_review_console_screen.dart#L159)
- `Review decision notes` [kod](../lib/company/business_review_console_screen.dart#L174)
- `Required: at least 5 characters` [kod](../lib/company/business_review_console_screen.dart#L178)
- `Cancel` [kod](../lib/company/business_review_console_screen.dart#L192)
- `Confirm verification` [kod](../lib/company/business_review_console_screen.dart#L209)
- `Save decision` [kod](../lib/company/business_review_console_screen.dart#L210)
- `Decision saved.` [kod](../lib/company/business_review_console_screen.dart#L234)
- `Could not save decision. Refresh the submission and check required details.` [kod](../lib/company/business_review_console_screen.dart#L242)
- `Status` [kod](../lib/company/business_review_console_screen.dart#L271)
- `Workspace name` [kod](../lib/company/business_review_console_screen.dart#L274)
- `Country` [kod](../lib/company/business_review_console_screen.dart#L275)
- `Registration number` [kod](../lib/company/business_review_console_screen.dart#L278)
- `VAT number` [kod](../lib/company/business_review_console_screen.dart#L281)
- `Address line 1` [kod](../lib/company/business_review_console_screen.dart#L284)
- `Address line 2` [kod](../lib/company/business_review_console_screen.dart#L289)
- `City` [kod](../lib/company/business_review_console_screen.dart#L292)
- `Region` [kod](../lib/company/business_review_console_screen.dart#L293)
- `Postcode` [kod](../lib/company/business_review_console_screen.dart#L294)
- `Business activity` [kod](../lib/company/business_review_console_screen.dart#L297)
- `Business evidence` [kod](../lib/company/business_review_console_screen.dart#L302)
- `Reviewer notes` [kod](../lib/company/business_review_console_screen.dart#L307)
- `Close` [kod](../lib/company/business_review_console_screen.dart#L317)
- `Needs info` [kod](../lib/company/business_review_console_screen.dart#L326)
- `Reject` [kod](../lib/company/business_review_console_screen.dart#L335)
- `Verify` [kod](../lib/company/business_review_console_screen.dart#L344)
- `Business verification console` [kod](../lib/company/business_review_console_screen.dart#L356)
- `Refresh` [kod](../lib/company/business_review_console_screen.dart#L360)
- `Show submissions` [kod](../lib/company/business_review_console_screen.dart#L377)
- `All` [kod](../lib/company/business_review_console_screen.dart#L399)
- `Unable to load submissions. Check operator permissions.` [kod](../lib/company/business_review_console_screen.dart#L425)
- `No submissions.` [kod](../lib/company/business_review_console_screen.dart#L436)

Nieznany status trafia do UI w formie wartości z backendu. Nazwy firm, dane rejestrowe i uwagi operatora są danymi.

### manager_control_panel.dart

- `Manager access required.` [kod](../lib/company/manager_control_panel.dart#L43)
- `Assign a van to a driver` [kod](../lib/company/manager_control_panel.dart#L123)
- `The change will be saved in the vehicle history.` [kod](../lib/company/manager_control_panel.dart#L130)
- `Driver` [kod](../lib/company/manager_control_panel.dart#L140)
- `New van` [kod](../lib/company/manager_control_panel.dart#L164)
- `Unassign van` [kod](../lib/company/manager_control_panel.dart#L169)
- `Save assignment` [kod](../lib/company/manager_control_panel.dart#L200)
- `no vehicle` [kod](../lib/company/manager_control_panel.dart#L212)
- `Confirm assignment` [kod](../lib/company/manager_control_panel.dart#L219)
- `Confirm` [kod](../lib/company/manager_control_panel.dart#L228)
- `Vehicle assignment saved.` [kod](../lib/company/manager_control_panel.dart#L247)
- `Assignment failed` [kod](../lib/company/manager_control_panel.dart#L251)
- `Manager control panel` [kod](../lib/company/manager_control_panel.dart#L269)
- `Refresh` [kod](../lib/company/manager_control_panel.dart#L272)
- `Try again` [kod](../lib/company/manager_control_panel.dart#L295)
- `Workshop connections` [kod](../lib/company/manager_control_panel.dart#L323)
- `Fleet ↔ Garage repairs` [kod](../lib/company/manager_control_panel.dart#L332)
- `Vans` [kod](../lib/company/manager_control_panel.dart#L349)
- `Assigned` [kod](../lib/company/manager_control_panel.dart#L354)
- `Open defects` [kod](../lib/company/manager_control_panel.dart#L359)
- `Open repairs` [kod](../lib/company/manager_control_panel.dart#L364)
- `Quick actions` [kod](../lib/company/manager_control_panel.dart#L372)
- `Change van` [kod](../lib/company/manager_control_panel.dart#L382)
- `Add defect` [kod](../lib/company/manager_control_panel.dart#L387)
- `Add repair` [kod](../lib/company/manager_control_panel.dart#L392)
- `Requests ({count})` [kod](../lib/company/manager_control_panel.dart#L397)
- `Drivers and their vans` [kod](../lib/company/manager_control_panel.dart#L407)
- `No drivers yet.` [kod](../lib/company/manager_control_panel.dart#L415)
- `Unassigned` [kod](../lib/company/manager_control_panel.dart#L445)
- `Change` [kod](../lib/company/manager_control_panel.dart#L454)
- `Vehicle overview` [kod](../lib/company/manager_control_panel.dart#L467)
- `Available` [kod](../lib/company/manager_control_panel.dart#L484)

Komunikat odczytu i szczegóły błędu przypisania mogą zawierać surowy tekst backendu. Typowe statusy pojazdów przechodzą przez słownik. Wartość spoza słownika jest formatowana z kodu.

### company_screen.dart

- `No active, unlinked driver record with the same email address.` [kod](../lib/company/company_screen.dart#L291)
- `Link driver account` [kod](../lib/company/company_screen.dart#L305)
- `Driver` [kod](../lib/company/company_screen.dart#L318)
- `Link` [kod](../lib/company/company_screen.dart#L344)
- `Driver account linked.` [kod](../lib/company/company_screen.dart#L364)
- `Business verification console` [kod](../lib/company/company_screen.dart#L427)
- `Review and verify business applications` [kod](../lib/company/company_screen.dart#L432)
- `Subscription and billing` [kod](../lib/company/company_screen.dart#L468)
- `Choose a plan and test Stripe Checkout` [kod](../lib/company/company_screen.dart#L473)
- `Create another fleet` [kod](../lib/company/company_screen.dart#L491)
- `Separate vehicles, drivers and billing` [kod](../lib/company/company_screen.dart#L496)
- `Van change requests` [kod](../lib/company/company_screen.dart#L535)
- `Link driver record` [kod](../lib/company/company_screen.dart#L813)

Typowe role przechodzą przez słownik. Wartość spoza słownika jest formatowana z kodu. Błędy wybranych operacji mogą zawierać surowy tekst backendu. Wyjątki Sign in first i Resend has not accepted the message są przechwytywane przez tłumaczony komunikat email_smoke_failed.

### staff_invitation_screen.dart

- `Invite workshop staff` [kod](../lib/garage/staff_invitation_screen.dart#L22)
- `Accept a workshop invitation` [kod](../lib/garage/staff_invitation_screen.dart#L22)
- `Could not confirm that the invitation was created.` [kod](../lib/garage/staff_invitation_screen.dart#L42)
- `Check the code and sign in with the invited email address.` [kod](../lib/garage/staff_invitation_screen.dart#L46)
- `The workshop needs an active subscription or trial to create an invitation.` [kod](../lib/garage/staff_invitation_screen.dart#L93)
- `Staff email` [kod](../lib/garage/staff_invitation_screen.dart#L133)
- `Invitation code` [kod](../lib/garage/staff_invitation_screen.dart#L134)
- `Role` [kod](../lib/garage/staff_invitation_screen.dart#L141)
- `Mechanic` [kod](../lib/garage/staff_invitation_screen.dart#L146)
- `Service adviser` [kod](../lib/garage/staff_invitation_screen.dart#L151)
- `Create code` [kod](../lib/garage/staff_invitation_screen.dart#L168)
- `Accept invitation` [kod](../lib/garage/staff_invitation_screen.dart#L169)
- `Share this one-time code securely with the invitee. It expires after 48 hours.` [kod](../lib/garage/staff_invitation_screen.dart#L174)
- `Copy code` [kod](../lib/garage/staff_invitation_screen.dart#L190)

Kod zaproszenia jest treścią generowaną dla użytkownika.
