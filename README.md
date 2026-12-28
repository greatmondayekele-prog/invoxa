# Invoxa by GEM

A clean, fast invoice app for Nigerian small businesses. Create professional
invoices in seconds, track who has paid and who still owes you, and share
receipts straight to WhatsApp as a PDF or text.

Built by **GEM Graphics & Animation**.

## Features

- Create, edit and delete invoices with automatic numbering (INV-0001, ...)
- Itemised billing: quantity × unit price, line totals, discount % and VAT %
- Paid / Unpaid status with one tap
- Dashboard: total invoiced, paid and outstanding amounts
- Search invoices by customer name or invoice number, filter by status
- Reports: paid vs unpaid summary and your top customers
- Business profile: name, phone, email, address and bank details for payment
- Share invoices as a polished PDF receipt or WhatsApp-friendly text
- Copy bank details in one tap
- Everything is stored on the phone — no account, no internet needed
- Amounts in Naira (₦)

## Download the APK

1. Open the **Actions** tab of this repository.
2. Open the latest successful **Build APK** run.
3. Under **Artifacts**, download **invoxa-apk**.
4. Unzip it and install `Invoxa.apk` on your Android phone.
   Allow "install unknown apps" for your browser/file manager if asked.

## Building

The Android platform is scaffolded in CI. On every push to `main`,
GitHub Actions sets up Flutter (stable), generates the launcher icons,
builds a release APK and uploads it as the `invoxa-apk` artifact.

To build locally with Flutter installed:

```bash
flutter create --platforms=android --org com.gem --project-name invoxa .
# restore lib/main.dart and pubspec.yaml from this repo, then:
base64 -d assets/icon.png.b64 > assets/icon.png
flutter pub get
dart run flutter_launcher_icons
flutter build apk --release
```

---

Invoxa by GEM Graphics & Animation — Lagos, Nigeria.
