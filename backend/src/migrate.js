const bcrypt = require('bcryptjs');
const { pool } = require('./db');

async function convertIntColumnToNumeric12_2(client, table, column) {
  const check = await client.query(
    `SELECT data_type
     FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2`,
    [table, column]
  );
  if (check.rowCount === 0) return;
  const dtype = check.rows[0].data_type;
  if (dtype === 'integer' || dtype === 'bigint' || dtype === 'smallint') {
    await client.query(
      `ALTER TABLE ${table}
       ALTER COLUMN ${column} DROP DEFAULT`
    );
    await client.query(
      `ALTER TABLE ${table}
       ALTER COLUMN ${column} TYPE NUMERIC(12, 2)
       USING ROUND((${column}::numeric / 100.0), 2)`
    );
    await client.query(
      `ALTER TABLE ${table}
       ALTER COLUMN ${column} SET DEFAULT 0.00`
    );
    console.log(`Converted ${table}.${column} from ${dtype} cents -> NUMERIC(12, 2)`);
  }
}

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
        user_id UUID REFERENCES users(id) ON DELETE CASCADE,
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        price NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (price >= 0),
        cost NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (cost >= 0),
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

      CREATE TABLE IF NOT EXISTS stock_movements (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        user_id UUID REFERENCES users(id) ON DELETE SET NULL,
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        item_id UUID NOT NULL REFERENCES items(id) ON DELETE CASCADE,
        movement_type TEXT NOT NULL,
        qty_change NUMERIC(12, 3) NOT NULL,
        unit_cost NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        note TEXT NOT NULL DEFAULT '',
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      );

      CREATE TABLE IF NOT EXISTS customers (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        user_id UUID REFERENCES users(id) ON DELETE CASCADE,
        business_id UUID NOT NULL REFERENCES businesses(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        tin TEXT NOT NULL DEFAULT '',
        balance NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        credit_limit NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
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
        bill_discount NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        total NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        vat_total NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        received NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        change_given NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        credit NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        sold_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
        UNIQUE (business_id, client_id)
      );

      CREATE TABLE IF NOT EXISTS sale_lines (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        sale_id UUID NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
        item_id UUID NOT NULL REFERENCES items(id) ON DELETE RESTRICT,
        item_name TEXT NOT NULL,
        unit_price NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        qty NUMERIC(12, 3) NOT NULL,
        discount NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        line_total NUMERIC(12, 2) NOT NULL DEFAULT 0.00
      );

      CREATE TABLE IF NOT EXISTS sale_payments (
        id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
        sale_id UUID NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
        method TEXT NOT NULL CHECK (method IN ('cash', 'qr', 'card', 'bank', 'credit')),
        amount NUMERIC(12, 2) NOT NULL DEFAULT 0.00,
        reference TEXT NOT NULL DEFAULT ''
      );
    `);

    // Add user_id columns to existing items & customers tables if missing
    await client.query(`
      ALTER TABLE items ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES users(id) ON DELETE CASCADE;
      ALTER TABLE customers ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES users(id) ON DELETE CASCADE;
      CREATE INDEX IF NOT EXISTS idx_items_user_id ON items(user_id);
      CREATE INDEX IF NOT EXISTS idx_items_user_barcode ON items(user_id, barcode);
      CREATE INDEX IF NOT EXISTS idx_items_barcode ON items(barcode);
      CREATE INDEX IF NOT EXISTS idx_customers_user_id ON customers(user_id);
    `);

    // Convert any legacy INTEGER cents columns to NUMERIC(12, 2) rupees (e.g. 52000 -> 520.00)
    await convertIntColumnToNumeric12_2(client, 'items', 'price');
    await convertIntColumnToNumeric12_2(client, 'items', 'cost');
    await convertIntColumnToNumeric12_2(client, 'stock_movements', 'unit_cost');
    await convertIntColumnToNumeric12_2(client, 'customers', 'balance');
    await convertIntColumnToNumeric12_2(client, 'customers', 'credit_limit');
    await convertIntColumnToNumeric12_2(client, 'sales', 'bill_discount');
    await convertIntColumnToNumeric12_2(client, 'sales', 'total');
    await convertIntColumnToNumeric12_2(client, 'sales', 'vat_total');
    await convertIntColumnToNumeric12_2(client, 'sales', 'received');
    await convertIntColumnToNumeric12_2(client, 'sales', 'change_given');
    await convertIntColumnToNumeric12_2(client, 'sales', 'credit');
    await convertIntColumnToNumeric12_2(client, 'sale_lines', 'unit_price');
    await convertIntColumnToNumeric12_2(client, 'sale_lines', 'discount');
    await convertIntColumnToNumeric12_2(client, 'sale_lines', 'line_total');
    await convertIntColumnToNumeric12_2(client, 'sale_payments', 'amount');

    // Seed default initial owner account ONLY if users table is completely empty
    const totalUsersRes = await client.query(`SELECT COUNT(*)::int AS cnt FROM users`);
    if (totalUsersRes.rows[0].cnt === 0) {
      const insBiz = await client.query(
        `INSERT INTO businesses (name, vat_registered, vat_rate_bps, prices_include_vat, invoice_code, seller_phone)
         VALUES ($1, TRUE, 1800, TRUE, 'INV', '0769084080')
         RETURNING id`,
        ['Ventro Store']
      );
      const businessId = insBiz.rows[0].id;
      const ownerHash = await bcrypt.hash('admin123', 10);
      const insOwner = await client.query(
        `INSERT INTO users (business_id, name, email, password_hash, role, language)
         VALUES ($1, 'Store Owner', 'owner@ventreo.com', $2, 'owner', 'en')
         RETURNING id`,
        [businessId, ownerHash]
      );
      const ownerId = insOwner.rows[0].id;

      await client.query(
        `INSERT INTO items (user_id, business_id, name, price, cost, barcode, sku, category, unit, stock_qty, reorder_level, taxable)
         VALUES
           ($1, $2, 'Ceylon Milk Tea 400g', 520.00, 430.00, '4791111000011', 'TEA-400', 'Beverages', 'pack', 24, 5, TRUE),
           ($1, $2, 'Basmati Rice 1kg', 380.00, 310.00, '4791111000028', 'RICE-1K', 'Groceries', 'kg', 45, 10, FALSE),
           ($1, $2, 'Bottled Water 1.5L', 150.00, 95.00, '4791111000035', 'WAT-15', 'Beverages', 'pcs', 12, 5, TRUE),
           ($1, $2, 'Fresh Coconut Oil 500ml', 680.00, 540.00, '4791111000042', 'OIL-500', 'Groceries', 'pcs', 14, 4, TRUE)`,
        [ownerId, businessId]
      );
    }

    // Backfill user_id on any existing items & customers that don't have user_id set yet
    await client.query(`
      UPDATE items i
      SET user_id = (
        SELECT u.id FROM users u
        WHERE u.business_id = i.business_id
        ORDER BY (u.role = 'owner') DESC, u.created_at ASC
        LIMIT 1
      )
      WHERE i.user_id IS NULL;

      UPDATE customers c
      SET user_id = (
        SELECT u.id FROM users u
        WHERE u.business_id = c.business_id
        ORDER BY (u.role = 'owner') DESC, u.created_at ASC
        LIMIT 1
      )
      WHERE c.user_id IS NULL;
    `);

    await client.query('COMMIT');
    console.log('Neon PostgreSQL schema migrated (NUMERIC(12,2) + user_id) successfully.');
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
