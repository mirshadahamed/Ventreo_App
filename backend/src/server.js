const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });

const Fastify = require('fastify');
const cors = require('@fastify/cors');
const jwt = require('@fastify/jwt');
const bcrypt = require('bcryptjs');
const { pool } = require('./db');
const { migrateAndSeed } = require('./migrate');

const app = Fastify({
  logger: true,
  bodyLimit: 10 * 1024 * 1024, // 10 MB for Base64 camera/gallery product photos
});

app.register(cors, { origin: true });
app.register(jwt, {
  secret: process.env.JWT_SECRET || 'ventreo_fallback_dev_secret',
});

// Exact decimal money helpers: internal math in integer cents, DB & JSON in decimal rupees (e.g. 500.00)
function rupeesToCents(val) {
  const num = Number(val);
  if (!Number.isFinite(num)) return 0;
  return Math.round(num * 100);
}

function centsToDbDecimal(cents) {
  return (Math.round(cents) / 100).toFixed(2);
}

function dbNumericToNumber(val) {
  const num = Number(val);
  if (!Number.isFinite(num)) return 0;
  return Number(num.toFixed(2));
}

function formatItem(row) {
  return {
    id: row.id,
    user_id: row.user_id || null,
    name: row.name,
    price: dbNumericToNumber(row.price),
    cost: dbNumericToNumber(row.cost),
    barcode: row.barcode || '',
    sku: row.sku || '',
    category: row.category || '',
    unit: row.unit || 'pcs',
    stock_qty: Number(row.stock_qty),
    reorder_level: Number(row.reorder_level),
    taxable: Boolean(row.taxable),
    image_url: row.image_url || '',
  };
}

function formatBusiness(row) {
  return {
    id: row.id,
    name: row.name,
    vat_registered: Boolean(row.vat_registered),
    vat_rate_bps: Number(row.vat_rate_bps),
    prices_include_vat: Boolean(row.prices_include_vat),
    invoice_code: row.invoice_code || 'INV',
    receipt_footer: row.receipt_footer || '',
    seller_phone: row.seller_phone || '',
    address: row.address || '',
    vat_reg_no: row.vat_reg_no || '',
  };
}

function calculateLineVat({
  netCents,
  vatRegistered,
  itemTaxable,
  vatRateBps,
  pricesIncludeVat,
}) {
  if (netCents <= 0) return { exVat: 0, vat: 0, total: 0 };
  if (!vatRegistered || !itemTaxable || vatRateBps <= 0) {
    return { exVat: netCents, vat: 0, total: netCents };
  }
  if (pricesIncludeVat) {
    const vat = Math.round((netCents * vatRateBps) / (10000 + vatRateBps));
    return { exVat: netCents - vat, vat, total: netCents };
  }
  const vat = Math.round((netCents * vatRateBps) / 10000);
  return { exVat: netCents, vat, total: netCents + vat };
}

app.decorate('authenticate', async function (request, reply) {
  try {
    await request.jwtVerify();
  } catch (_err) {
    return reply
      .code(401)
      .send({ error: 'unauthorized', message: 'Invalid or expired token' });
  }
});

function requireStockRole(request, reply) {
  const role = request.user?.role;
  if (role !== 'owner' && role !== 'manager') {
    reply.code(403).send({
      error: 'forbidden',
      message: 'Only owner or manager can manage items and stock.',
    });
    return false;
  }
  return true;
}

// --- Health Check ---
app.get('/', async () => {
  return { service: 'Ventro Cloud API', ok: true };
});

app.get('/api/health', async () => {
  const res = await pool.query('SELECT NOW() AS server_time');
  return {
    ok: true,
    database: 'neon_postgresql',
    money_format: 'decimal_2dp',
    server_time: res.rows[0].server_time,
  };
});

// --- 1. Auth (Register + Login + Me + Business Profile) ---
app.post('/api/auth/register', async (request, reply) => {
  const body = request.body || {};
  const name = String(body.name || '').trim();
  const email = String(body.email || '').trim().toLowerCase();
  const password = String(body.password || '');
  const businessName =
    String(body.business_name || '').trim() || `${name || 'My'} Store`;
  const phone = String(body.phone || '').trim();
  const address = String(body.address || '').trim() || 'Sri Lanka';
  const vatRegNo = String(body.vat_reg_no || '').trim();

  if (!name || !email || !password) {
    return reply.code(400).send({
      error: 'bad_request',
      message: 'Full name, email, and password are required.',
    });
  }
  if (password.length < 4) {
    return reply.code(400).send({
      error: 'bad_request',
      message: 'Password must be at least 4 characters.',
    });
  }

  const client = await pool.connect();
  try {
    await client.query('BEGIN');

    const existing = await client.query(
      `SELECT id FROM users WHERE LOWER(email) = $1 LIMIT 1`,
      [email]
    );
    if (existing.rowCount > 0) {
      await client.query('ROLLBACK');
      return reply.code(409).send({
        error: 'email_taken',
        message: 'An account with this email already exists. Please sign in.',
      });
    }

    const bizIns = await client.query(
      `INSERT INTO businesses
         (name, vat_registered, vat_rate_bps, prices_include_vat, invoice_code, seller_phone, address, vat_reg_no)
       VALUES ($1, TRUE, 1800, TRUE, 'INV', $2, $3, $4)
       RETURNING *`,
      [businessName, phone, address, vatRegNo]
    );
    const business = bizIns.rows[0];

    const passwordHash = await bcrypt.hash(password, 10);
    const userIns = await client.query(
      `INSERT INTO users (business_id, name, email, password_hash, role, language)
       VALUES ($1, $2, $3, $4, 'owner', 'en')
       RETURNING *`,
      [business.id, name, email, passwordHash]
    );
    const user = userIns.rows[0];

    await client.query('COMMIT');

    const token = app.jwt.sign(
      {
        sub: user.id,
        business_id: user.business_id,
        role: user.role,
        email: user.email,
      },
      { expiresIn: '30d' }
    );

    return reply.code(201).send({
      token,
      user: {
        id: user.id,
        business_id: user.business_id,
        name: user.name,
        email: user.email,
        role: user.role,
        language: user.language,
      },
      business: formatBusiness(business),
    });
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

app.post('/api/auth/login', async (request, reply) => {
  const { email, password } = request.body || {};
  if (!email || !password) {
    return reply
      .code(400)
      .send({ error: 'bad_request', message: 'Email and password are required.' });
  }

  const userRes = await pool.query(
    `SELECT * FROM users WHERE LOWER(email) = LOWER($1) LIMIT 1`,
    [String(email).trim()]
  );
  if (userRes.rowCount === 0) {
    return reply
      .code(401)
      .send({ error: 'invalid_credentials', message: 'Invalid email or password.' });
  }

  const user = userRes.rows[0];
  const valid = await bcrypt.compare(String(password), user.password_hash);
  if (!valid) {
    return reply
      .code(401)
      .send({ error: 'invalid_credentials', message: 'Invalid email or password.' });
  }

  const bizRes = await pool.query(`SELECT * FROM businesses WHERE id = $1`, [
    user.business_id,
  ]);
  const business = bizRes.rows[0];

  const token = app.jwt.sign(
    {
      sub: user.id,
      business_id: user.business_id,
      role: user.role,
      email: user.email,
    },
    { expiresIn: '30d' }
  );

  return {
    token,
    user: {
      id: user.id,
      business_id: user.business_id,
      name: user.name,
      email: user.email,
      role: user.role,
      language: user.language,
    },
    business: formatBusiness(business),
  };
});

app.get('/api/me', { preValidation: [app.authenticate] }, async (request, reply) => {
  const userRes = await pool.query(`SELECT * FROM users WHERE id = $1`, [
    request.user.sub,
  ]);
  if (userRes.rowCount === 0) {
    return reply.code(401).send({ error: 'unauthorized', message: 'User not found.' });
  }
  const user = userRes.rows[0];
  const bizRes = await pool.query(`SELECT * FROM businesses WHERE id = $1`, [
    user.business_id,
  ]);
  return {
    user: {
      id: user.id,
      business_id: user.business_id,
      name: user.name,
      email: user.email,
      role: user.role,
      language: user.language,
    },
    business: formatBusiness(bizRes.rows[0]),
  };
});

app.patch('/api/business', { preValidation: [app.authenticate] }, async (request, reply) => {
  const body = request.body || {};
  const upd = await pool.query(
    `UPDATE businesses
     SET name = COALESCE(NULLIF($1, ''), name),
         seller_phone = COALESCE($2, seller_phone),
         address = COALESCE($3, address),
         vat_reg_no = COALESCE($4, vat_reg_no)
     WHERE id = $5
     RETURNING *`,
    [
      body.name !== undefined ? String(body.name).trim() : '',
      body.seller_phone !== undefined ? String(body.seller_phone).trim() : null,
      body.address !== undefined ? String(body.address).trim() : null,
      body.vat_reg_no !== undefined ? String(body.vat_reg_no).trim() : null,
      request.user.business_id,
    ]
  );
  if (upd.rowCount === 0) {
    return reply.code(404).send({ error: 'not_found' });
  }
  return formatBusiness(upd.rows[0]);
});

// --- 2. Items & Stock (Scoped by user_id in 1 shared Neon DB) ---
app.get('/api/items', { preValidation: [app.authenticate] }, async (request) => {
  const q = String(request.query?.q || '').trim();
  const limit = Math.min(Math.max(Number(request.query?.limit) || 500, 1), 1000);
  const userId = request.user.sub;

  const res = q
    ? await pool.query(
        `SELECT * FROM items
         WHERE user_id = $1
           AND (name ILIKE $2 OR barcode ILIKE $2 OR sku ILIKE $2 OR category ILIKE $2)
         ORDER BY updated_at DESC, name ASC
         LIMIT $3`,
        [userId, `%${q}%`, limit]
      )
    : await pool.query(
        `SELECT * FROM items
         WHERE user_id = $1
         ORDER BY updated_at DESC, name ASC
         LIMIT $2`,
        [userId, limit]
      );
  return res.rows.map(formatItem);
});

app.get(
  '/api/items/barcode/:code',
  { preValidation: [app.authenticate] },
  async (request, reply) => {
    const code = String(request.params.code || '').trim();
    const res = await pool.query(
      `SELECT * FROM items WHERE user_id = $1 AND barcode = $2 LIMIT 1`,
      [request.user.sub, code]
    );
    if (res.rowCount === 0) {
      return reply.code(404).send({ error: 'not_found' });
    }
    return formatItem(res.rows[0]);
  }
);

app.post('/api/items', { preValidation: [app.authenticate] }, async (request, reply) => {
  if (!requireStockRole(request, reply)) return;
  const body = request.body || {};
  const name = String(body.name || '').trim();
  if (!name) {
    return reply
      .code(400)
      .send({ error: 'bad_request', message: 'Item name is required.' });
  }

  const priceDec = centsToDbDecimal(rupeesToCents(body.price));
  const costDec = centsToDbDecimal(rupeesToCents(body.cost));
  const barcode = String(body.barcode || '').trim();
  const sku = String(body.sku || '').trim();
  const category = String(body.category || '').trim();
  const unit = String(body.unit || 'pcs').trim();
  const reorderLevel = Number(body.reorder_level ?? 5);
  const openingStock = Number(body.opening_stock ?? 0);
  const taxable = body.taxable === undefined ? true : Boolean(body.taxable);
  const imageUrl = String(body.image_url || '').trim();
  const userId = request.user.sub;
  const businessId = request.user.business_id;

  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const ins = await client.query(
      `INSERT INTO items
         (user_id, business_id, name, price, cost, barcode, sku, category, unit, stock_qty, reorder_level, taxable, image_url)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
       RETURNING *`,
      [
        userId,
        businessId,
        name,
        priceDec,
        costDec,
        barcode,
        sku,
        category,
        unit,
        openingStock,
        reorderLevel,
        taxable,
        imageUrl,
      ]
    );
    const item = ins.rows[0];
    if (openingStock > 0) {
      await client.query(
        `INSERT INTO stock_movements (business_id, item_id, user_id, movement_type, qty_change, unit_cost, note)
         VALUES ($1, $2, $3, 'opening_stock', $4, $5, 'Opening stock')`,
        [businessId, item.id, userId, openingStock, costDec]
      );
    }
    await client.query('COMMIT');
    return reply.code(201).send(formatItem(item));
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

app.patch(
  '/api/items/:id',
  { preValidation: [app.authenticate] },
  async (request, reply) => {
    if (!requireStockRole(request, reply)) return;
    const itemId = request.params.id;
    const userId = request.user.sub;
    const body = request.body || {};

    const fields = [];
    const values = [];
    let idx = 1;

    const allowed = [
      ['name', (v) => String(v).trim()],
      ['price', (v) => centsToDbDecimal(rupeesToCents(v))],
      ['cost', (v) => centsToDbDecimal(rupeesToCents(v))],
      ['barcode', (v) => String(v).trim()],
      ['category', (v) => String(v).trim()],
      ['unit', (v) => String(v).trim()],
      ['reorder_level', (v) => Number(v)],
      ['taxable', (v) => Boolean(v)],
      ['image_url', (v) => String(v).trim()],
    ];

    for (const [col, transform] of allowed) {
      if (body[col] !== undefined) {
        fields.push(`${col} = $${idx++}`);
        values.push(transform(body[col]));
      }
    }

    if (fields.length === 0) {
      const existing = await pool.query(
        `SELECT * FROM items WHERE id = $1 AND user_id = $2`,
        [itemId, userId]
      );
      if (existing.rowCount === 0) {
        return reply.code(404).send({ error: 'not_found' });
      }
      return formatItem(existing.rows[0]);
    }

    fields.push(`updated_at = NOW()`);
    values.push(itemId, userId);

    const res = await pool.query(
      `UPDATE items SET ${fields.join(', ')}
       WHERE id = $${idx++} AND user_id = $${idx}
       RETURNING *`,
      values
    );
    if (res.rowCount === 0) {
      return reply.code(404).send({ error: 'not_found' });
    }
    return formatItem(res.rows[0]);
  }
);

app.post(
  '/api/stock/receive',
  { preValidation: [app.authenticate] },
  async (request, reply) => {
    if (!requireStockRole(request, reply)) return;
    const { item_id, qty, cost, note } = request.body || {};
    const parsedQty = Number(qty);
    if (!item_id || !parsedQty || parsedQty <= 0) {
      return reply.code(400).send({
        error: 'bad_request',
        message: 'Valid item_id and positive qty are required.',
      });
    }
    const unitCostDec = centsToDbDecimal(rupeesToCents(cost));
    const userId = request.user.sub;

    const client = await pool.connect();
    try {
      await client.query('BEGIN');
      const upd = await client.query(
        `UPDATE items
         SET stock_qty = stock_qty + $1,
             cost = $2,
             updated_at = NOW()
         WHERE id = $3 AND user_id = $4
         RETURNING *`,
        [parsedQty, unitCostDec, item_id, userId]
      );
      if (upd.rowCount === 0) {
        await client.query('ROLLBACK');
        return reply.code(404).send({ error: 'not_found', message: 'Item not found.' });
      }
      await client.query(
        `INSERT INTO stock_movements (business_id, item_id, user_id, movement_type, qty_change, unit_cost, note)
         VALUES ($1, $2, $3, 'receive', $4, $5, $6)`,
        [
          request.user.business_id,
          item_id,
          userId,
          parsedQty,
          unitCostDec,
          String(note || '').trim(),
        ]
      );
      await client.query('COMMIT');
      return formatItem(upd.rows[0]);
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }
);

// --- 3. Customers (Scoped by user_id) ---
app.get('/api/customers', { preValidation: [app.authenticate] }, async (request) => {
  const q = String(request.query?.q || '').trim();
  const userId = request.user.sub;
  const res = q
    ? await pool.query(
        `SELECT * FROM customers
         WHERE user_id = $1 AND (name ILIKE $2 OR phone ILIKE $2 OR tin ILIKE $2)
         ORDER BY name ASC LIMIT 200`,
        [userId, `%${q}%`]
      )
    : await pool.query(
        `SELECT * FROM customers WHERE user_id = $1 ORDER BY name ASC LIMIT 200`,
        [userId]
      );
  return res.rows.map((r) => ({
    id: r.id,
    name: r.name,
    phone: r.phone || '',
    balance: dbNumericToNumber(r.balance),
    credit_limit: dbNumericToNumber(r.credit_limit),
    tin: r.tin || '',
  }));
});

app.post(
  '/api/customers',
  { preValidation: [app.authenticate] },
  async (request, reply) => {
    const body = request.body || {};
    const name = String(body.name || '').trim();
    if (!name) {
      return reply
        .code(400)
        .send({ error: 'bad_request', message: 'Customer name is required.' });
    }
    const isCashier = request.user.role === 'cashier';
    const creditLimitDec = isCashier
      ? '0.00'
      : centsToDbDecimal(rupeesToCents(body.credit_limit));
    const openingBalanceDec = isCashier
      ? '0.00'
      : centsToDbDecimal(rupeesToCents(body.opening_balance));

    const res = await pool.query(
      `INSERT INTO customers (user_id, business_id, name, phone, tin, balance, credit_limit)
       VALUES ($1, $2, $3, $4, $5, $6, $7)
       RETURNING *`,
      [
        request.user.sub,
        request.user.business_id,
        name,
        String(body.phone || '').trim(),
        String(body.tin || '').trim(),
        openingBalanceDec,
        creditLimitDec,
      ]
    );
    const r = res.rows[0];
    return reply.code(201).send({
      id: r.id,
      name: r.name,
      phone: r.phone || '',
      balance: dbNumericToNumber(r.balance),
      credit_limit: dbNumericToNumber(r.credit_limit),
      tin: r.tin || '',
    });
  }
);

// --- 4. Sales / Billing (Scoped by user_id, decimal money in Neon) ---
app.get('/api/sales', { preValidation: [app.authenticate] }, async (request) => {
  const userId = request.user.sub;
  const salesRes = await pool.query(
    `SELECT s.*, c.name AS customer_name, c.phone AS customer_phone
     FROM sales s
     LEFT JOIN customers c ON c.id = s.customer_id
     WHERE s.user_id = $1
     ORDER BY s.sold_at DESC
     LIMIT 100`,
    [userId]
  );
  if (salesRes.rowCount === 0) return [];

  const saleIds = salesRes.rows.map((r) => r.id);
  const linesRes = await pool.query(
    `SELECT * FROM sale_lines WHERE sale_id = ANY($1::uuid[])`,
    [saleIds]
  );
  const payRes = await pool.query(
    `SELECT * FROM sale_payments WHERE sale_id = ANY($1::uuid[])`,
    [saleIds]
  );

  const linesBySale = new Map();
  for (const l of linesRes.rows) {
    const arr = linesBySale.get(l.sale_id) || [];
    arr.push({
      item_id: l.item_id,
      item_name: l.item_name,
      unit_price: dbNumericToNumber(l.unit_price),
      qty: Number(l.qty),
      discount: dbNumericToNumber(l.discount),
      line_total: dbNumericToNumber(l.line_total),
    });
    linesBySale.set(l.sale_id, arr);
  }

  const paysBySale = new Map();
  for (const p of payRes.rows) {
    const arr = paysBySale.get(p.sale_id) || [];
    arr.push({
      method: p.method,
      amount: dbNumericToNumber(p.amount),
      reference: p.reference || '',
    });
    paysBySale.set(p.sale_id, arr);
  }

  return salesRes.rows.map((s) => ({
    id: s.id,
    receipt_no: s.receipt_no,
    tax_invoice_no: s.tax_invoice_no,
    share_token: s.share_token,
    bill_discount: dbNumericToNumber(s.bill_discount),
    total: dbNumericToNumber(s.total),
    vat_total: dbNumericToNumber(s.vat_total),
    received: dbNumericToNumber(s.received),
    change_given: dbNumericToNumber(s.change_given),
    credit: dbNumericToNumber(s.credit),
    sold_at: s.sold_at,
    customer: s.customer_id
      ? {
          id: s.customer_id,
          name: s.customer_name || 'Customer',
          phone: s.customer_phone || '',
        }
      : null,
    lines: linesBySale.get(s.id) || [],
    payments: paysBySale.get(s.id) || [],
  }));
});

app.post('/api/sales', { preValidation: [app.authenticate] }, async (request, reply) => {
  const body = request.body || {};
  const userId = request.user.sub;
  const businessId = request.user.business_id;
  const clientId = String(body.client_id || '').trim();
  if (!clientId) {
    return reply
      .code(400)
      .send({ error: 'bad_request', message: 'client_id is required.' });
  }

  const linesInput = Array.isArray(body.lines) ? body.lines : [];
  const paymentsInput = Array.isArray(body.payments) ? body.payments : [];
  if (linesInput.length === 0) {
    return reply
      .code(400)
      .send({ error: 'bad_request', message: 'At least one sale line is required.' });
  }

  const client = await pool.connect();
  try {
    await client.query('BEGIN');

    // Idempotent check
    const dup = await client.query(
      `SELECT * FROM sales WHERE business_id = $1 AND client_id = $2 LIMIT 1`,
      [businessId, clientId]
    );
    if (dup.rowCount > 0) {
      await client.query('COMMIT');
      const s = dup.rows[0];
      return reply.code(200).send({
        id: s.id,
        receipt_no: s.receipt_no,
        tax_invoice_no: s.tax_invoice_no,
        share_token: s.share_token,
        total: dbNumericToNumber(s.total),
        vat_total: dbNumericToNumber(s.vat_total),
        received: dbNumericToNumber(s.received),
        change_given: dbNumericToNumber(s.change_given),
        credit: dbNumericToNumber(s.credit),
      });
    }

    const bizRes = await client.query(
      `SELECT * FROM businesses WHERE id = $1 FOR UPDATE`,
      [businessId]
    );
    const biz = bizRes.rows[0];

    const resolvedLines = [];
    let grossSubtotalCents = 0;
    let lineDiscountSumCents = 0;
    let netBeforeBillDiscCents = 0;

    for (const l of linesInput) {
      const qty = Number(l.qty);
      const discCents = Math.max(0, rupeesToCents(l.discount));
      if (!l.item_id || !qty || qty <= 0) {
        await client.query('ROLLBACK');
        return reply
          .code(400)
          .send({ error: 'bad_request', message: 'Invalid line item or qty.' });
      }
      const itemRes = await client.query(
        `SELECT * FROM items WHERE id = $1 AND user_id = $2 FOR UPDATE`,
        [l.item_id, userId]
      );
      if (itemRes.rowCount === 0) {
        await client.query('ROLLBACK');
        return reply
          .code(404)
          .send({ error: 'not_found', message: `Item ${l.item_id} not found.` });
      }
      const dbItem = itemRes.rows[0];
      const unitPriceCents = rupeesToCents(dbItem.price);
      const grossCents = Math.round(unitPriceCents * qty);
      const netCents = Math.max(0, grossCents - discCents);
      grossSubtotalCents += grossCents;
      lineDiscountSumCents += discCents;
      netBeforeBillDiscCents += netCents;
      resolvedLines.push({
        dbItem,
        unitPriceCents,
        qty,
        discCents,
        grossCents,
        netCents,
      });
    }

    const billDiscountCents = Math.max(0, rupeesToCents(body.bill_discount));
    if (request.user.role === 'cashier') {
      const maxAllowed = Math.round((grossSubtotalCents * 10) / 100);
      if (lineDiscountSumCents + billDiscountCents > maxAllowed) {
        await client.query('ROLLBACK');
        return reply.code(403).send({
          error: 'discount_limit_exceeded',
          message: 'Cashier discount cannot exceed 10%.',
        });
      }
    }

    let vatTotalCents = 0;
    let totalCents = 0;
    let remainingBillDisc = Math.min(billDiscountCents, netBeforeBillDiscCents);

    for (let i = 0; i < resolvedLines.length; i++) {
      const rl = resolvedLines[i];
      let lineBillDisc = 0;
      if (remainingBillDisc > 0 && netBeforeBillDiscCents > 0) {
        if (i === resolvedLines.length - 1) {
          lineBillDisc = remainingBillDisc;
        } else {
          lineBillDisc = Math.min(
            remainingBillDisc,
            Math.round((billDiscountCents * rl.netCents) / netBeforeBillDiscCents)
          );
        }
        remainingBillDisc -= lineBillDisc;
      }
      const effectiveNet = Math.max(0, rl.netCents - lineBillDisc);
      const vb = calculateLineVat({
        netCents: effectiveNet,
        vatRegistered: Boolean(biz.vat_registered),
        itemTaxable: Boolean(rl.dbItem.taxable),
        vatRateBps: Number(biz.vat_rate_bps),
        pricesIncludeVat: Boolean(biz.prices_include_vat),
      });
      vatTotalCents += vb.vat;
      totalCents += vb.total;
    }

    const allowedMethods = new Set(['cash', 'qr', 'card', 'bank', 'credit']);
    let nonCashNonCreditCents = 0;
    let cashPaidCents = 0;
    let creditPaidCents = 0;

    for (const p of paymentsInput) {
      const method = String(p.method || '').toLowerCase();
      const amountCents = rupeesToCents(p.amount);
      if (!allowedMethods.has(method) || amountCents <= 0) {
        await client.query('ROLLBACK');
        return reply.code(400).send({
          error: 'bad_request',
          message: 'Invalid payment method or amount.',
        });
      }
      if (method === 'cash') cashPaidCents += amountCents;
      else if (method === 'credit') creditPaidCents += amountCents;
      else nonCashNonCreditCents += amountCents;
    }

    const customerId = body.customer_id || null;
    if (creditPaidCents > 0 && !customerId) {
      await client.query('ROLLBACK');
      return reply.code(400).send({
        error: 'bad_request',
        message: 'customer_id is required for credit sales.',
      });
    }
    if (nonCashNonCreditCents + creditPaidCents > totalCents) {
      await client.query('ROLLBACK');
      return reply.code(400).send({
        error: 'bad_request',
        message: 'Non-cash payments cannot exceed sale total.',
      });
    }
    const totalTenderedCents = cashPaidCents + nonCashNonCreditCents + creditPaidCents;
    if (totalTenderedCents < totalCents) {
      await client.query('ROLLBACK');
      return reply
        .code(400)
        .send({ error: 'bad_request', message: 'Insufficient payment amount.' });
    }

    const receivedCents = cashPaidCents + nonCashNonCreditCents;
    const changeGivenCents = Math.max(0, totalTenderedCents - totalCents);

    const receiptSeq = Number(biz.next_receipt_seq);
    const taxSeq = Number(biz.next_tax_seq);
    const receiptNo = `${biz.invoice_code || 'INV'}-${String(receiptSeq).padStart(4, '0')}`;
    const taxInvoiceNo = biz.vat_registered
      ? `TAX-${String(taxSeq).padStart(4, '0')}`
      : null;

    await client.query(
      `UPDATE businesses
       SET next_receipt_seq = next_receipt_seq + 1,
           next_tax_seq = next_tax_seq + $1
       WHERE id = $2`,
      [biz.vat_registered ? 1 : 0, businessId]
    );

    const soldAt = body.sold_at ? new Date(body.sold_at) : new Date();
    const saleIns = await client.query(
      `INSERT INTO sales
         (business_id, client_id, user_id, customer_id, receipt_no, tax_invoice_no,
          bill_discount, total, vat_total, received, change_given, credit, sold_at)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
       RETURNING *`,
      [
        businessId,
        clientId,
        userId,
        customerId,
        receiptNo,
        taxInvoiceNo,
        centsToDbDecimal(billDiscountCents),
        centsToDbDecimal(totalCents),
        centsToDbDecimal(vatTotalCents),
        centsToDbDecimal(receivedCents),
        centsToDbDecimal(changeGivenCents),
        centsToDbDecimal(creditPaidCents),
        soldAt,
      ]
    );
    const sale = saleIns.rows[0];

    for (const rl of resolvedLines) {
      await client.query(
        `INSERT INTO sale_lines (sale_id, item_id, item_name, unit_price, qty, discount, line_total)
         VALUES ($1, $2, $3, $4, $5, $6, $7)`,
        [
          sale.id,
          rl.dbItem.id,
          rl.dbItem.name,
          centsToDbDecimal(rl.unitPriceCents),
          rl.qty,
          centsToDbDecimal(rl.discCents),
          centsToDbDecimal(rl.netCents),
        ]
      );
      await client.query(
        `UPDATE items
         SET stock_qty = GREATEST(0, stock_qty - $1),
             updated_at = NOW()
         WHERE id = $2 AND user_id = $3`,
        [rl.qty, rl.dbItem.id, userId]
      );
      await client.query(
        `INSERT INTO stock_movements (business_id, item_id, user_id, movement_type, qty_change, unit_cost, note)
         VALUES ($1, $2, $3, 'sale', $4, $5, $6)`,
        [
          businessId,
          rl.dbItem.id,
          userId,
          -rl.qty,
          rl.dbItem.cost,
          `Sale ${receiptNo}`,
        ]
      );
    }

    for (const p of paymentsInput) {
      await client.query(
        `INSERT INTO sale_payments (sale_id, method, amount, reference)
         VALUES ($1, $2, $3, $4)`,
        [
          sale.id,
          String(p.method).toLowerCase(),
          centsToDbDecimal(rupeesToCents(p.amount)),
          String(p.reference || ''),
        ]
      );
    }

    if (creditPaidCents > 0 && customerId) {
      await client.query(
        `UPDATE customers
         SET balance = balance + $1
         WHERE id = $2 AND user_id = $3`,
        [centsToDbDecimal(creditPaidCents), customerId, userId]
      );
    }

    await client.query('COMMIT');

    return reply.code(201).send({
      id: sale.id,
      receipt_no: sale.receipt_no,
      tax_invoice_no: sale.tax_invoice_no,
      share_token: sale.share_token,
      total: dbNumericToNumber(sale.total),
      vat_total: dbNumericToNumber(sale.vat_total),
      received: dbNumericToNumber(sale.received),
      change_given: dbNumericToNumber(sale.change_given),
      credit: dbNumericToNumber(sale.credit),
    });
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

let readyPromise = null;
async function ensureReady() {
  if (!readyPromise) {
    readyPromise = app.ready();
  }
  return readyPromise;
}

async function start() {
  await migrateAndSeed();
  const port = Number(process.env.PORT) || 3001;
  const host = process.env.HOST || '0.0.0.0';
  await app.listen({ port, host });
}

if (require.main === module) {
  start().catch((err) => {
    app.log.error(err);
    process.exit(1);
  });
}

module.exports = { app, ensureReady };
