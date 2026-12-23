// A tiny shop page that asks FeatureGate what to show, using the TypeScript SDK.
//
//   npm install && FEATUREGATE_API_KEY=... npm start
import { createServer } from "node:http";
import { FeatureGateClient } from "@featuregate/server-sdk";

if (!process.env.FEATUREGATE_API_KEY) {
  console.error("Set FEATUREGATE_API_KEY first. bin/rails demo:key prints one.");
  process.exit(1);
}

const client = new FeatureGateClient({
  apiKey: process.env.FEATUREGATE_API_KEY,
  baseUrl: process.env.FEATUREGATE_BASE_URL ?? "http://127.0.0.1:3000",
  logger: console,
});
const buttons = { control: "Place order", green: "Place order", "one-tap": "Buy with one tap" };

const server = createServer(async (request, response) => {
  // Only digits, so the number is safe to print in the page.
  const customer = new URL(request.url, "http://localhost").searchParams.get("customer")?.match(/^\d{1,6}$/)?.[0] ?? "1";
  const context = { targeting_key: `customer-${customer}` };
  const [checkout, button] = await Promise.all([
    client.evaluate("new-checkout", context, false),
    client.string("checkout-button", context, "control"),
  ]);

  response.writeHead(200, { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" });
  response.end(`<!doctype html>
<html lang="en">
<title>Checkout example</title>
<style>
  body { font: 16px/1.5 system-ui, sans-serif; max-width: 34rem; margin: 3rem auto; padding: 0 1rem; }
  button { font: inherit; padding: .5rem 1rem; border: 1px solid #555; border-radius: 4px; background: #fff; }
  .green { background: #1b7a43; color: #fff; }
</style>
<h1>${checkout.value === true ? "Checkout on one page" : "Checkout, step 1 of 3"}</h1>
<p><button class="${button === "green" ? "green" : ""}">${buttons[button] ?? buttons.control}</button></p>
<p>Customer ${customer}. new-checkout is ${checkout.value === true ? "on" : "off"} (${checkout.source === "api" ? "from FeatureGate" : "local default"}). The button is "${button in buttons ? button : "control"}".</p>
<p><a href="?customer=${Number(customer) + 1}">Next customer</a></p>
</html>`);
});

const port = Number(process.env.PORT ?? 4000);
server.listen(port, "127.0.0.1", () => console.log(`Checkout example: http://localhost:${port}`));
