// Demo shops have no real Stripe charges, so the web's payment details call fails for them.
// For recordings, answer those two calls with the same demo details the iPhone app shows.
export async function demoPaymentRoutes(page) {
  const json = (data) => ({ status: 200, contentType: "application/json", body: JSON.stringify({ result: data }) });
  await page.route("**/getPaymentReceiptDetail", (r) => r.fulfill(json({
    receiptNumber: "1042", serviceLabel: "Forearm piece", totalPaidCents: 43972,
    stripeReceiptUrl: "https://getbookking.com/", lineItems: [],
  })));
  await page.route("**/getChargeRefundStatus", (r) => r.fulfill(json({
    refundBlocked: false, remainingRefundableCents: 43972, amountRefundedCents: 0,
  })));
}
export async function clearDemoRoutes(page) {
  await page.unroute("**/getPaymentReceiptDetail").catch(() => {});
  await page.unroute("**/getChargeRefundStatus").catch(() => {});
}
