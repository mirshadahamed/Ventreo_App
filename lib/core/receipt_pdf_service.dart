import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../providers/cart_provider.dart';
import 'models.dart';
import 'money.dart';

/// Generates supermarket-style thermal PDF receipts and shares them via WhatsApp or OS share sheet.
class ReceiptPdfService {
  ReceiptPdfService._();

  static const MethodChannel _waChannel =
      MethodChannel('com.dattreo.ventreo_mobile/whatsapp_pdf');

  /// Builds the PDF document bytes matching the Sri Lankan supermarket receipt template.
  static Future<Uint8List> buildPdfBytes({
    required BusinessConfig business,
    required CompletedSale completed,
    required String cashierName,
    Customer? customer,
    DateTime? issuedAt,
  }) async {
    final doc = pw.Document(
      title: 'Receipt ${completed.sale.receiptNo}',
      author: business.name,
    );

    final font = pw.Font.courier();
    final boldFont = pw.Font.courierBold();
    final now = issuedAt ?? DateTime.now();
    final sale = completed.sale;

    final dateStr = DateFormat('dd/MM/yyyy').format(now);
    final timeStr = DateFormat('HH:mm:ss').format(now);
    final shortCashier = cashierName.trim().isEmpty
        ? 'STAFF'
        : cashierName.trim().split(RegExp(r'\s+')).first.toUpperCase();
    final custLabel =
        (customer != null && customer.name.trim().isNotEmpty)
            ? customer.name.trim().toUpperCase()
            : 'WALK-IN';

    final totalQty =
        completed.lines.fold<double>(0, (sum, line) => sum + line.qty);

    final phoneDigits =
        (customer?.phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final cardSuffix = phoneDigits.length >= 4
        ? phoneDigits.substring(phoneDigits.length - 4)
        : '0001';
    final pointsEarned = sale.total / 10000.0;

    const ink = PdfColors.grey900;
    const muted = PdfColors.grey800;

    pw.TextStyle mono({
      double size = 8.4,
      bool bold = false,
      PdfColor color = ink,
    }) {
      return pw.TextStyle(
        font: bold ? boldFont : font,
        fontSize: size,
        color: color,
      );
    }

    pw.Widget dashedDivider({double vertical = 5}) {
      return pw.Container(
        margin: pw.EdgeInsets.symmetric(vertical: vertical),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(
              color: PdfColors.grey800,
              width: 0.7,
              style: pw.BorderStyle.dashed,
            ),
          ),
        ),
      );
    }

    pw.Widget kvRow(
      String left,
      String right, {
      bool bold = false,
      double size = 8.5,
    }) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Text(left, style: mono(size: size, bold: bold)),
            ),
            pw.Text(right, style: mono(size: size, bold: bold)),
          ],
        ),
      );
    }

    final pageFormat = PdfPageFormat(
      96 * PdfPageFormat.mm,
      double.infinity,
      marginAll: 4 * PdfPageFormat.mm,
    );

    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (context) {
          return pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 12,
            ),
            decoration: pw.BoxDecoration(
              color: PdfColors.white,
              border: pw.Border.all(
                color: PdfColors.blueGrey300,
                width: 0.7,
                style: pw.BorderStyle.dashed,
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                // 1. Store Header
                pw.Text(
                  business.name.trim().toUpperCase(),
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 13.5, bold: true),
                ),
                if (business.tagline.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 2),
                  pw.Text(
                    business.tagline.trim(),
                    textAlign: pw.TextAlign.center,
                    style: mono(size: 9.5, bold: true),
                  ),
                ],
                if (business.address.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 3),
                  pw.Text(
                    business.address.trim(),
                    textAlign: pw.TextAlign.center,
                    style: mono(size: 8.3, color: muted),
                  ),
                ],
                if (business.sellerPhone.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 1.5),
                  pw.Text(
                    'Tel: ${business.sellerPhone.trim()}',
                    textAlign: pw.TextAlign.center,
                    style: mono(size: 8.3, color: muted),
                  ),
                ],
                if (business.vatRegistered &&
                    business.vatRegNo.trim().isNotEmpty) ...[
                  pw.SizedBox(height: 1.5),
                  pw.Text(
                    'VAT Reg No: ${business.vatRegNo.trim()}',
                    textAlign: pw.TextAlign.center,
                    style: mono(size: 8.3, color: muted),
                  ),
                ],

                dashedDivider(vertical: 6),

                // 2. Bill Metadata
                kvRow('Date: $dateStr', 'Time: $timeStr', size: 8.1),
                kvRow('Bill No: ${sale.receiptNo}', 'Cashier: $shortCashier',
                    size: 8.1),
                kvRow('POS: 01', 'Cust: $custLabel', size: 8.1),

                dashedDivider(vertical: 5),

                // 3. Item Table Header
                pw.Row(
                  children: [
                    pw.Expanded(
                      flex: 46,
                      child: pw.Text('ITEM', style: mono(size: 8.5, bold: true)),
                    ),
                    pw.Expanded(
                      flex: 14,
                      child: pw.Text(
                        'QTY',
                        textAlign: pw.TextAlign.right,
                        style: mono(size: 8.5, bold: true),
                      ),
                    ),
                    pw.Expanded(
                      flex: 20,
                      child: pw.Text(
                        'PRICE',
                        textAlign: pw.TextAlign.right,
                        style: mono(size: 8.5, bold: true),
                      ),
                    ),
                    pw.Expanded(
                      flex: 20,
                      child: pw.Text(
                        'AMT',
                        textAlign: pw.TextAlign.right,
                        style: mono(size: 8.5, bold: true),
                      ),
                    ),
                  ],
                ),

                dashedDivider(vertical: 5),

                // 4. Item Rows
                for (final line in completed.lines)
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 2.2),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Expanded(
                          flex: 46,
                          child: pw.Text(
                            line.item.name,
                            style: mono(size: 8.3),
                          ),
                        ),
                        pw.Expanded(
                          flex: 14,
                          child: pw.Text(
                            QtyHelper.format(line.qty),
                            textAlign: pw.TextAlign.right,
                            style: mono(size: 8.3),
                          ),
                        ),
                        pw.Expanded(
                          flex: 20,
                          child: pw.Text(
                            Money.toInputText(line.item.price),
                            textAlign: pw.TextAlign.right,
                            style: mono(size: 8.3),
                          ),
                        ),
                        pw.Expanded(
                          flex: 20,
                          child: pw.Text(
                            Money.toInputText(line.grossCents),
                            textAlign: pw.TextAlign.right,
                            style: mono(size: 8.3),
                          ),
                        ),
                      ],
                    ),
                  ),

                dashedDivider(vertical: 6),

                // 5. Item & Qty Summary
                kvRow(
                  'No. of Items: ${completed.lines.length}',
                  'Total Qty: ${QtyHelper.format(totalQty)}',
                  size: 8.3,
                ),

                dashedDivider(vertical: 6),

                // 6. Totals
                kvRow(
                  'GROSS TOTAL',
                  Money.toInputText(completed.grossSubtotalCents),
                  size: 8.5,
                ),
                if (completed.totalDiscountCents > 0)
                  kvRow(
                    customer != null ? 'LOYALTY DISCOUNT' : 'DISCOUNT',
                    '-${Money.toInputText(completed.totalDiscountCents)}',
                    size: 8.5,
                  ),
                if (sale.vatTotal > 0 && !business.pricesIncludeVat)
                  kvRow(
                    'VAT (${(business.vatRateBps / 100).toStringAsFixed(0)}%)',
                    Money.toInputText(sale.vatTotal),
                    size: 8.5,
                  ),

                dashedDivider(vertical: 5),

                kvRow(
                  'NET TOTAL (LKR)',
                  Money.toInputText(sale.total),
                  bold: true,
                  size: 10.5,
                ),
                if (sale.vatTotal > 0 && business.pricesIncludeVat)
                  kvRow(
                    'Incl. VAT (${(business.vatRateBps / 100).toStringAsFixed(0)}%)',
                    Money.toInputText(sale.vatTotal),
                    size: 7.6,
                  ),

                dashedDivider(vertical: 5),

                // 7. Payments & Balance
                if (completed.payments.isNotEmpty)
                  for (final p in completed.payments)
                    kvRow(
                      p.method == PaymentMethod.credit
                          ? 'CREDIT'
                          : '${p.method.label.toUpperCase()} PAID',
                      Money.toInputText(p.amountCents),
                      size: 8.5,
                    )
                else
                  kvRow(
                    'CASH PAID',
                    Money.toInputText(sale.received),
                    size: 8.5,
                  ),
                kvRow(
                  'BALANCE',
                  Money.toInputText(sale.changeGiven),
                  size: 8.5,
                ),

                dashedDivider(vertical: 6),

                // 8. Loyalty Summary
                pw.Text(
                  '*** LOYALTY SUMMARY ***',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 8.6, bold: true),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Card No: ****-****-$cardSuffix',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 8.0, color: muted),
                ),
                pw.SizedBox(height: 1.5),
                pw.Text(
                  'Points Earned: ${pointsEarned.toStringAsFixed(2)}',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 8.0, color: muted),
                ),
                pw.SizedBox(height: 1.5),
                pw.Text(
                  'Total Points: ${pointsEarned.toStringAsFixed(2)}',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 8.0, color: muted),
                ),

                // 9. Savings Callout
                if (completed.totalDiscountCents > 0) ...[
                  dashedDivider(vertical: 6),
                  pw.Text(
                    '*** YOU SAVED Rs. ${Money.toInputText(completed.totalDiscountCents)} ***',
                    textAlign: pw.TextAlign.center,
                    style: mono(size: 9.5, bold: true),
                  ),
                ],

                dashedDivider(vertical: 6),

                // 10. Footer
                pw.Text(
                  business.receiptFooter.trim().isNotEmpty
                      ? business.receiptFooter.trim()
                      : 'Thank you for shopping with us!',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 8.8, bold: true),
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Goods once sold are not returnable.',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 7.6, color: muted),
                ),
                pw.SizedBox(height: 1.5),
                pw.Text(
                  'Please check your balance before leaving the counter.',
                  textAlign: pw.TextAlign.center,
                  style: mono(size: 7.6, color: muted),
                ),
              ],
            ),
          );
        },
      ),
    );

    return doc.save();
  }

  /// Writes the generated PDF receipt to a temporary file ready for sharing.
  static Future<File> writeTempReceiptPdf({
    required BusinessConfig business,
    required CompletedSale completed,
    required String cashierName,
    Customer? customer,
  }) async {
    final bytes = await buildPdfBytes(
      business: business,
      completed: completed,
      cashierName: cashierName,
      customer: customer,
    );
    final dir = await getTemporaryDirectory();
    final safeNo =
        completed.sale.receiptNo.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final file = File('${dir.path}/Invoice_$safeNo.pdf');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Sends the PDF invoice directly into the customer's WhatsApp chat on Android
  /// (falling back to the system share sheet on iOS or if WhatsApp is unavailable).
  static Future<void> sendPdfToWhatsApp({
    required BusinessConfig business,
    required CompletedSale completed,
    required String cashierName,
    required String? normalizedCustomerPhone,
    Customer? customer,
  }) async {
    final file = await writeTempReceiptPdf(
      business: business,
      completed: completed,
      cashierName: cashierName,
      customer: customer,
    );
    final caption =
        '${business.name} • Invoice ${completed.sale.receiptNo} (${Money.format(completed.sale.total)})';

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final ok = await _waChannel.invokeMethod<bool>('sendPdfToWhatsApp', {
          'filePath': file.path,
          'phone': normalizedCustomerPhone ?? '',
          'caption': caption,
        });
        if (ok == true) return;
      } catch (_) {
        // Fall back to SharePlus below.
      }
    }

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        text: caption,
      ),
    );
  }

  /// Opens the system share sheet to save, print, or send the PDF receipt anywhere.
  static Future<void> sharePdf({
    required BusinessConfig business,
    required CompletedSale completed,
    required String cashierName,
    Customer? customer,
  }) async {
    final file = await writeTempReceiptPdf(
      business: business,
      completed: completed,
      cashierName: cashierName,
      customer: customer,
    );
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/pdf')],
        subject: '${business.name} Invoice ${completed.sale.receiptNo}',
      ),
    );
  }
}
