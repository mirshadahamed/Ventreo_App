const bcrypt = require('bcryptjs');
const { pool } = require('./db');

async function migrateAndSeed() {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');

    await client.query(`CREATE EXTENSION IF NOT EXISTS "pgcrypto";`);

    await client.query(`
      CREATE TABLE IF NOT EXISTS businesses (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        name TEXT NOT NULL,
        vat_registered BOOLEAN NOT NULL DEFAULT TRUE,
        vat_rate_bps INTEGER NOT NULL DEFAULT 1800,
        prices_include_vat BOOLEAN NOT NULL DEFAULT TRUE,
        invoice_code TEXT NOT NULL DEFAULT 'INV',
        receipt_footer TEXT NOT NULL DEFAULT 'Thank you for shopping with us!',
        seller_phone TEXT NOT NULL DEFAULT '0769084080',
        address TEXT NOT NULL DEFAULT 'Main Street, Colombo',
        vat_reg_no TEXT NOT NULL DEFAULT '114000000-7000',
        next_receipt_seq INTEGER NOT NULL DEFAULT 1,
        next_tax_seq INTEGER NOT NULL DEFAULT 1,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE TABLE IF NOT EXISTS users (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        role TEXT NOT NULL CHECK (role IN ('owner', 'manager', 'cashier')),
        language TEXT NOT NULL DEFAULT 'en',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE TABLE IF NOT EXISTS items (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        price INTEGER NOT NULL CHECK (price >= 0),
        cost INTEGER NOT NULL DEFAULT 0 CHECK (cost >= 0),
        barcode TEXT NOT NULL DEFAULT '',
        sku TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        unit TEXT NOT NULL DEFAULT 'pcs',
        stock_qty NUMERIC(12, 3) NOT NULL DEFAULT 0,
        reorder_level NUMERIC(12, 3) NOT NULL DEFAULT 5,
        taxable BOOLEAN NOT NULL DEFAULT TRUE,
        image_url TEXT NOT NULL DEFAULT '',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE INDEX IF NOT EXISTS idx_items_business_barcode
        ON items(business_id, barcode);

      CREATE TABLE IF NOT EXISTS stock_movements (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        item_id UUID NOT NULL REFERENCES items(id) ON DELETE CASCADE,
        user_id UUID REFERENCES users(id) ON DELETE SET NULL,
        movement_type TEXT NOT NULL,
        qty_change NUMERIC(12, 3) NOT NULL,
        unit_cost INTEGER NOT NULL DEFAULT 0,
        note TEXT NOT NULL DEFAULT '',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE TABLE IF NOT EXISTS customers (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        tin TEXT NOT NULL DEFAULT '',
        balance INTEGER NOT NULL DEFAULT 0,
        credit_limit INTEGER NOT NULL DEFAULT 0,
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE TABLE IF NOT EXISTS sales (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        client_id TEXT NOT NULL,
        user_id UUID REFERENCES users(id) ON DELETE SET NULL,
        customer_id UUID REFERENCES customers(id) ON DELETE SET NULL,
        receipt_no TEXT NOT NULL,
        tax_invoice_no TEXT,
        share_token TEXT NOT NULL DEFAULT encode(gen_random_bytes(12), 'hex'),
        bill_discount INTEGER NOT NULL DEFAULT 0,
        total INTEGER NOT NULL,
        vat_total INTEGER NOT NULL DEFAULT 0,
        received INTEGER NOT NULL DEFAULT 0,
        change_given INTEGER NOT NULL DEFAULT 0,
        credit INTEGER NOT NULL DEFAULT 0,
        sold_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        UNIQUE (business_id, client_id)
      );

      CREATE TABLE IF NOT EXISTS sale_lines (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        sale_id UUID NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
        item_id UUID NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        item_name TEXT NOT NULL,
        unit_price INTEGER NOT NULL,
        qty NUMERIC(12, 3) NOT NULL,
        discount INTEGER NOT NULL DEFAULT 0,
        line_total INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS sale_payments (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        sale_id UUID NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
        method TEXT NOT NULL CHECK (method IN ('cash', 'qr', 'card', 'bank', 'credit')),
        amount INTEGER NOT NULL,
        reference TEXT NOT NULL DEFAULT ''
      );
    `);

    // Seed default business & accounts if empty
    const bizRes = await client.query(`SELECT id FROM businesses LIMIT 1`);
    let businessId;
    if (bizRes.rowCount === 0) {
      const insBiz = await client.query(
        `INSERT INTO businesses (name, vat_registered, vat_rate_bps, prices_include_vat, invoice_code, seller_phone)
         VALUES ($1, TRUE, 1800, TRUE, 'INV', '0769084080')
         RETURNING id`,
        ['Ventreo Supermarket']
      );
      businessId = insBiz.rows[0].id;
    } else {
      businessId = bizRes.rows[0].id;
    }

    const userRes = await client.query(
      `SELECT COUNT(*)::int AS cnt FROM users WHERE business_id = $1`,
      [businessId]
    );
    if (userRes.rows[0].cnt === 0) {
      const ownerHash = await bcrypt.hash('admin123', 10);
      const cashierHash = await bcrypt.hash('cashier123', 10);
      await client.query(
        `INSERT INTO users (business_id, name, email, password_hash, role, language)
         VALUES
           ($1, 'Store Owner', 'owner@ventreo.com', $2, 'owner', 'en'),
           ($1, 'Counter Cashier', 'cashier@ventreo.com', $3, 'cashier', 'en')
         ON CONFLICT (email) DO NOTHING`,
        [businessId, ownerHash, cashierHash]
      );
    }

    const itemRes = await client.query(
      `SELECT COUNT(*)::int AS cnt FROM items WHERE business_id = $1`,
      [businessId]
    );
    if (itemRes.rows[0].cnt === 0) {
      await client.query(
        `INSERT INTO items (business_id, name, price, cost, barcode, sku, category, unit, stock_qty, reorder_level, taxable)
         VALUES
           ($1, 'Ceylon Milk Tea 400g', 52000, 43000, '4791111000011', 'TEA-400', 'Beverages', 'pack', 24, 5, TRUE),
           ($1, 'Basmati Rice 1kg', 38000, 31000, '4791111000028', 'RICE-1K', 'Groceries', 'kg', 45, 10, FALSE),
           ($1, 'Bottled Water 1.5L', 15000, 9500, '4791111000035', 'WAT-15', 'Beverages', 'pcs', 12, 5, TRUE),
           ($1, 'Fresh Coconut Oil 500ml', 68000, 54000, '4791111000042', 'OIL-500', 'Groceries', 'pcs', 14, 4, TRUE)`,
        [businessId]
      );
    }

    const custRes = await client.query(
      `SELECT COUNT(*)::int AS cnt FROM customers WHERE business_id = $1`,
      [businessId]
    );
    if (custRes.rows[0].cnt === 0) {
      await client.query(
        `INSERT INTO customers (business_id, name, phone, credit_limit, balance)
         VALUES ($1, 'Nimal Perera', '0771234567', 5000000, 0)`,
        [businessId]
      );
    }

    await client.query('COMMIT');
    console.log('Neon PostgreSQL schema migrated and seeded successfully.');
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

if (require.main === module) {
  migrateAndSeed()
    .then(() => pool.end())
    .catch((err) => {
      console.error('Migration failed:', err);
      process.exit(1);
    });
}

module.exports = { migrateAndSeed };
