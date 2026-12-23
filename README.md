# Ventreo Mobile

Flutter mobile POS & barcode stock app by **Dattreo**, connecting to the Ventreo ERP backend (Fastify + PostgreSQL, `apps/api`) over REST + JWT.

## Features
- **Mobile Bill** – scan or tap items into a bill, line/bill discounts (cashier capped at 10%), VAT preview, split payments (cash, QR, card, bank, credit), idempotent `client_id` sales.
- **Scan & Stock** (owner/manager) – live barcode scanning (EAN-13, EAN-8, UPC-A, Code-128, Code-39, QR), create/edit items, receive stock.
- Automatic stock decrement after each sale with low-stock alerts.
- Bluetooth thermal printer (58mm ESC/POS) receipt printing.
- WhatsApp receipt sharing via `https://wa.me/94...`.
- Configurable server Base URL stored in secure storage.

## Data rules
- All money values are integer cents (LKR × 100).
- Quantities are doubles with up to 3 decimal places.

## Run
```bash
flutter pub get
flutter run
```

> Note: the app currently opens directly in **preview mode** (sample data, no login). Use the account menu → *Connect to Server (Sign In)* to log in to a real backend.
