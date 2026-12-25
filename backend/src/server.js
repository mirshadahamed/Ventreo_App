const path = require('path');
require('dotenv').config({ path: path.join(__dirname, '..', '.env') });

const Fastify = require('fastify');
const cors = require('@fastify/cors');
const jwt = require('@fastify/jwt');
const bcrypt = require('bcryptjs');
const { pool } = require('./db');
const { migrateAndSeed } = require('./migrate');

const app = Fastify({ logger: true });

app.register(cors, { origin: true });
app.register(jwt, {
  secret: process.env.JWT_SECRET || 'ventreo_fallback_dev_secret',
});

function formatItem(row) {
  return {
    id: row.id,
    name: row.name,
    price: Number(row.price),
    cost: Number(row.cost),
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
    seller_phone: row.seller_phone || '0769084080',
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
    return reply.code(401).send({ error: 'unauthorized', message: 'Invalid or expired token' });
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
app.get('/api/health', async () => {
  const res = await pool.query('SELECT NOW() AS server_time');
  return { ok: true, database: 'neon_postgresql', server_time: res.rows[0].server_time };
});

// --- 1. Auth ---
app.post('/api/auth/login', async (request, reply) => {
  const { email, password } = request.body || {};
  if (!email || !password) {
    return reply.code(400).send({ error: 'bad_request', message: 'Email and password are required.' });
  }

  const userRes = await pool.query(
    `SELECT * FROM users WHERE LOWER(email) = LOWER($1) LIMIT 1`,
    [String(email).trim()]
  );
  if (userRes.rowCount === 0) {
    return reply.code(401).send({ error: 'invalid_credentials', message: 'Invalid email or password.' });
  }

  const user = userRes.rows[0];
  const valid = await bcrypt.compare(String(password), user.password_hash);
  if (!valid) {
    return reply.code(401).send({ error: 'invalid_credentials', message: 'Invalid email or password.' });
  }

  const bizRes = await pool.query(`SELECT * FROM businesses WHERE id = $1`, [user.business_id]);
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
  const userRes = await pool.query(`SELECT * FROM users WHERE id = $1`, [request.user.sub]);
  if (userRes.rowCount === 0) {
    return reply.code(401).send({ error: 'unauthorized', message: 'User not found.' });
  }
  const user = userRes.rows[0];
  const bizRes = await pool.query(`SELECT * FROM businesses WHERE id = $1`, [user.business_id]);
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

// --- 2. Items & Stock ---
app.get('/api/items', { preValidation: [app.authenticate] }, async (request) => {
  const q = String(request.query?.q || '').trim();
  const limit = Math.min(Math.max(Number(request.query?.limit) || 500, 1), 1000);
  const businessId = request.user.business_id;

  let res;
  if (q) {
    res = await pool.query(
      `SELECT * FROM items
       WHERE business_id = $1
         AND (name ILIKE $2 OR barcode ILIKE $2 OR sku ILIKE $2 OR category ILIKE $2)
       ORDER BY updated_at DESC, name ASC
       LIMIT $3`,
      [businessId, `%${q}%`, limit]
    );
  } else {
    res = await pool.query(
      `SELECT * FROM items
       WHERE business_id = $1
       ORDER BY updated_at DESC, name ASC
       LIMIT $2`,
      [businessId, limit]
    );
  }
  return res.rows.map(formatItem);
});

app.get('/api/items/barcode/:code', { preValidation: [app.authenticate] }, async (request, reply) => {
  const code = String(request.params.code || '').trim();
  const res = await pool.query(
    `SELECT * FROM items WHERE business_id = $1 AND barcode = $2 LIMIT 1`,
    [request.user.business_id, code]
  );
  if (res.rowCount === 0) {
    return reply.code(404).send({ error: 'not_found' });
  }
  return formatItem(res.rows[0]);
});

app.post('/api/items', { preValidation: [app.authenticate] }, async (request, reply) => {
  if (!requireStockRole(request, reply)) return;
  const body = request.body || {};
  const name = String(body.name || '').trim();
  if (!name) {
    return reply.code(400).send({ error: 'bad_request', message: 'Item name is required.' });
  }

  const price = Math.round(Number(body.price) || 0);
  const cost = Math.round(Number(body.cost) || 0);
  const barcode = String(body.barcode || '').trim();
  const sku = String(body.sku || '').trim();
  const category = String(body.category || '').trim();
  const unit = String(body.unit || 'pcs').trim();
  const reorderLevel = Number(body.reorder_level ?? 5);
  const openingStock = Number(body.opening_stock ?? 0);
  const taxable = body.taxable === undefined ? true : Boolean(body.taxable);
  const imageUrl = String(body.image_url || '').trim();

  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const ins = await client.query(
      `INSERT INTO items
         (business_id, name, price, cost, barcode, sku, category, unit, stock_qty, reorder_level, taxable, image_url)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
       RETURNING *`,
      [
        request.user.business_id,
        name,
        price,
        cost,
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
        [request.user.business_id, item.id, request.user.sub, openingStock, cost]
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

app.patch('/api/items/:id', { preValidation: [app.authenticate] }, async (request, reply) => {
  if (!requireStockRole(request, reply)) return;
  const itemId = request.params.id;
  const body = request.body || {};

  const fields = [];
  const values = [];
  let idx = 1;

  const allowed = [
    ['name', (v) => String(v).trim()],
    ['price', (v) => Math.round(Number(v))],
    ['cost', (v) => Math.round(Number(v))],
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
      `SELECT * FROM items WHERE id = $1 AND business_id = $2`,
      [itemId, request.user.business_id]
    );
    if (existing.rowCount === 0) return reply.code(404).send({ error: 'not_found' });
    return formatItem(existing.rows[0]);
  }

  fields.push(`updated_at = NOW()`);
  values.push(itemId, request.user.business_id);

  const res = await pool.query(
    `UPDATE items SET ${fields.join(', ')}
     WHERE id = $${idx++} AND business_id = $${idx}
     RETURNING *`,
    values
  );
  if (res.rowCount === 0) {
    return reply.code(404).send({ error: 'not_found' });
  }
  return formatItem(res.rows[0]);
});

app.post('/api/stock/receive', { preValidation: [app.authenticate] }, async (request, reply) => {
  if (!requireStockRole(request, reply)) return;
  const { item_id, qty, cost, note } = request.body || {};
  const parsedQty = Number(qty);
  if (!item_id || !parsedQty || parsedQty <= 0) {
    return reply.code(400).send({ error: 'bad_request', message: 'Valid item_id and positive qty are required.' });
  }
  const unitCost = Math.round(Number(cost) || 0);

  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const upd = await client.query(
      `UPDATE items
       SET stock_qty = stock_qty + $1,
           cost = $2,
           updated_at = NOW()
       WHERE id = $3 AND business_id = $4
       RETURNING *`,
      [parsedQty, unitCost, item_id, request.user.business_id]
    );
    if (upd.rowCount === 0) {
      await client.query('ROLLBACK');
      return reply.code(404).send({ error: 'not_found', message: 'Item not found.' });
    }
    await client.query(
      `INSERT INTO stock_movements (business_id, item_id, user_id, movement_type, qty_change, unit_cost, note)
       VALUES ($1, $2, $3, 'receive', $4, $5, $6)`,
      [request.user.business_id, item_id, request.user.sub, parsedQty, unitCost, String(note || '').trim()]
    );
    await client.query('COMMIT');
    return formatItem(upd.rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

// --- 3. Customers ---
app.get('/api/customers', { preValidation: [app.authenticate] }, async (request) => {
  const q = String(request.query?.q || '').trim();
  const businessId = request.user.business_id;
  const res = q
    ? await pool.query(
        `SELECT * FROM customers
         WHERE business_id = $1 AND (name ILIKE $2 OR phone ILIKE $2 OR tin ILIKE $2)
         ORDER BY name ASC LIMIT 200`,
        [businessId, `%${q}%`]
      )
    : await pool.query(
        `SELECT * FROM customers WHERE business_id = $1 ORDER BY name ASC LIMIT 200`,
        [businessId]
      );
  return res.rows.map((r) => ({
    id: r.id,
    name: r.name,
    phone: r.phone || '',
    balance: Number(r.balance),
    credit_limit: Number(r.credit_limit),
    tin: r.tin || '',
  }));
});

app.post('/api/customers', { preValidation: [app.authenticate] }, async (request, reply) => {
  const body = request.body || {};
  const name = String(body.name || '').trim();
  if (!name) {
    return reply.code(400).send({ error: 'bad_request', message: 'Customer name is required.' });
  }
  const isCashier = request.user.role === 'cashier';
  const creditLimit = isCashier ? 0 : Math.round(Number(body.credit_limit) || 0);
  const openingBalance = isCashier ? 0 : Math.round(Number(body.opening_balance) || 0);

  const res = await pool.query(
    `INSERT INTO customers (business_id, name, phone, tin, balance, credit_limit)
     VALUES ($1, $2, $3, $4, $5, $6)
     RETURNING *`,
    [
      request.user.business_id,
      name,
      String(body.phone || '').trim(),
      String(body.tin || '').trim(),
      openingBalance,
      creditLimit,
    ]
  );
  const r = res.rows[0];
  return reply.code(201).send({
    id: r.id,
    name: r.name,
    phone: r.phone || '',
    balance: Number(r.balance),
    credit_limit: Number(r.credit_limit),
    tin: r.tin || '',
  });
});

// --- 4. Sales / Billing ---
app.post('/api/sales', { preValidation: [app.authenticate] }, async (request, reply) => {
  const body = request.body || {};
  const businessId = request.user.business_id;
  const clientId = String(body.client_id || '').trim();
  if (!clientId) {
    return reply.code(400).send({ error: 'bad_request', message: 'client_id is required.' });
  }

  const linesInput = Array.isArray(body.lines) ? body.lines : [];
  const paymentsInput = Array.isArray(body.payments) ? body.payments : [];
  if (linesInput.length === 0) {
    return reply.code(400).send({ error: 'bad_request', message: 'At least one sale line is required.' });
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
        total: Number(s.total),
        vat_total: Number(s.vat_total),
        received: Number(s.received),
        change_given: Number(s.change_given),
        credit: Number(s.credit),
      });
    }

    const bizRes = await client.query(
      `SELECT * FROM businesses WHERE id = $1 FOR UPDATE`,
      [businessId]
    );
    const biz = bizRes.rows[0];

    const resolvedLines = [];
    let grossSubtotal = 0;
    let lineDiscountSum = 0;
    let netBeforeBillDisc = 0;

    for (const l of linesInput) {
      const qty = Number(l.qty);
      const disc = Math.max(0, Math.round(Number(l.discount) || 0));
      if (!l.item_id || !qty || qty <= 0) {
        await client.query('ROLLBACK');
        return reply.code(400).send({ error: 'bad_request', message: 'Invalid line item or qty.' });
      }
      const itemRes = await client.query(
        `SELECT * FROM items WHERE id = $1 AND business_id = $2 FOR UPDATE`,
        [l.item_id, businessId]
      );
      if (itemRes.rowCount === 0) {
        await client.query('ROLLBACK');
        return reply.code(404).send({ error: 'not_found', message: `Item ${l.item_id} not found.` });
      }
      const dbItem = itemRes.rows[0];
      const gross = Math.round(Number(dbItem.price) * qty);
      const net = Math.max(0, gross - disc);
      grossSubtotal += gross;
      lineDiscountSum += disc;
      netBeforeBillDisc += net;
      resolvedLines.push({ dbItem, qty, disc, gross, net });
    }

    const billDiscount = Math.max(0, Math.round(Number(body.bill_discount) || 0));
    if (request.user.role === 'cashier') {
      const maxAllowed = Math.round((grossSubtotal * 10) / 100);
      if (lineDiscountSum + billDiscount > maxAllowed) {
        await client.query('ROLLBACK');
        return reply.code(403).send({
          error: 'discount_limit_exceeded',
          message: 'Cashier discount cannot exceed 10%.',
        });
      }
    }

    // VAT calculation matching mobile app 1:1
    let vatTotal = 0;
    let totalCents = 0;
    let remainingBillDisc = Math.min(billDiscount, netBeforeBillDisc);

    for (let i = 0; i < resolvedLines.length; i++) {
      const rl = resolvedLines[i];
      let lineBillDisc = 0;
      if (remainingBillDisc > 0 && netBeforeBillDisc > 0) {
        if (i === resolvedLines.length - 1) {
          lineBillDisc = remainingBillDisc;
        } else {
          lineBillDisc = Math.min(
            remainingBillDisc,
            Math.round((billDiscount * rl.net) / netBeforeBillDisc)
          );
        }
        remainingBillDisc -= lineBillDisc;
      }
      const effectiveNet = Math.max(0, rl.net - lineBillDisc);
      const vb = calculateLineVat({
        netCents: effectiveNet,
        vatRegistered: Boolean(biz.vat_registered),
        itemTaxable: Boolean(rl.dbItem.taxable),
        vatRateBps: Number(biz.vat_rate_bps),
        pricesIncludeVat: Boolean(biz.prices_include_vat),
      });
      vatTotal += vb.vat;
      totalCents += vb.total;
    }

    const allowedMethods = new Set(['cash', 'qr', 'card', 'bank', 'credit']);
    let nonCashNonCredit = 0;
    let cashPaid = 0;
    let creditPaid = 0;

    for (const p of paymentsInput) {
      const method = String(p.method || '').toLowerCase();
      const amount = Math.round(Number(p.amount) || 0);
      if (!allowedMethods.has(method) || amount <= 0) {
        await client.query('ROLLBACK');
        return reply.code(400).send({ error: 'bad_request', message: 'Invalid payment method or amount.' });
      }
      if (method === 'cash') cashPaid += amount;
      else if (method === 'credit') creditPaid += amount;
      else nonCashNonCredit += amount;
    }

    const customerId = body.customer_id || null;
    if (creditPaid > 0 && !customerId) {
      await client.query('ROLLBACK');
      return reply.code(400).send({ error: 'bad_request', message: 'customer_id is required for credit sales.' });
    }
    if (nonCashNonCredit + creditPaid > totalCents) {
      await client.query('ROLLBACK');
      return reply.code(400).send({ error: 'bad_request', message: 'Non-cash payments cannot exceed sale total.' });
    }
    const totalTendered = cashPaid + nonCashNonCredit + creditPaid;
    if (totalTendered < totalCents) {
      await client.query('ROLLBACK');
      return reply.code(400).send({ error: 'bad_request', message: 'Insufficient payment amount.' });
    }

    const received = cashPaid + nonCashNonCredit;
    const changeGiven = Math.max(0, totalTendered - totalCents);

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
        request.user.sub,
        customerId,
        receiptNo,
        taxInvoiceNo,
        billDiscount,
        totalCents,
        vatTotal,
        received,
        changeGiven,
        creditPaid,
        soldAt,
      ]
    );
    const sale = saleIns.rows[0];

    for (const rl of resolvedLines) {
      await client.query(
        `INSERT INTO sale_lines (sale_id, item_id, item_name, unit_price, qty, discount, line_total)
         VALUES ($1, $2, $3, $4, $5, $6, $7)`,
        [sale.id, rl.dbItem.id, rl.dbItem.name, rl.dbItem.price, rl.qty, rl.disc, rl.net]
      );
      await client.query(
        `UPDATE items
         SET stock_qty = GREATEST(0, stock_qty - $1),
             updated_at = NOW()
         WHERE id = $2`,
        [rl.qty, rl.dbItem.id]
      );
      await client.query(
        `INSERT INTO stock_movements (business_id, item_id, user_id, movement_type, qty_change, unit_cost, note)
         VALUES ($1, $2, $3, 'sale', $4, $5, $6)`,
        [businessId, rl.dbItem.id, request.user.sub, -rl.qty, rl.dbItem.cost, `Sale ${receiptNo}`]
      );
    }

    for (const p of paymentsInput) {
      await client.query(
        `INSERT INTO sale_payments (sale_id, method, amount, reference)
         VALUES ($1, $2, $3, $4)`,
        [sale.id, String(p.method).toLowerCase(), Math.round(Number(p.amount)), String(p.reference || '')]
      );
    }

    if (creditPaid > 0 && customerId) {
      await client.query(
        `UPDATE customers SET balance = balance + $1 WHERE id = $2 AND business_id = $3`,
        [creditPaid, customerId, businessId]
      );
    }

    await client.query('COMMIT');

    return reply.code(201).send({
      id: sale.id,
      receipt_no: sale.receipt_no,
      tax_invoice_no: sale.tax_invoice_no,
      share_token: sale.share_token,
      total: Number(sale.total),
      vat_total: Number(sale.vat_total),
      received: Number(sale.received),
      change_given: Number(sale.change_given),
      credit: Number(sale.credit),
    });
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
});

async function start() {
  await migrateAndSeed();
  const port = Number(process.env.PORT) || 3001;
  const host = process.env.HOST || '0.0.0.0';
  await app.listen({ port, host });
}

start().catch((err) => {
  app.log.error(err);
  process.exit(1);
});
