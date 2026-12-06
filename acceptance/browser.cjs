"use strict";
const assert = require("node:assert/strict");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);
const [base, postcode] = process.argv.slice(2);
async function main() {
  const browser = await chromium.launch({
    executablePath: process.env.CHROMIUM,
    chromiumSandbox: true,
    headless: true,
  });
  try {
    const page = await browser.newPage({
      viewport: { width: 980, height: 820 },
    });
    const scriptErrors = [];
    page.on("pageerror", (error) => scriptErrors.push(error.message));
    await page.goto(base);
    await page.waitForFunction(() =>
      document.querySelector("#edition").textContent.startsWith("Edition "),
    );
    await page.getByLabel("Postal code").fill(postcode);
    await page.getByRole("button", { name: "Search directory" }).click();
    await page.locator("#results li").first().waitFor();
    const data = await (
      await page.request.get(base + "/api/v1/search?postcode=" + postcode)
    ).json();
    const sample = data.addresses[0];
    assert.equal(
      await page.locator("#results li").count(),
      data.addresses.length,
    );
    await page.getByLabel("Locality").fill(sample.locality);
    await page.waitForFunction(
      () => document.querySelector("#places option") !== null,
    );
    await page.getByLabel("Street", { exact: true }).fill(sample.street);
    await page.waitForFunction(
      () => document.querySelector("#streets option") !== null,
    );
    await page.getByLabel("House number").fill(sample.house);
    await page.getByRole("button", { name: "Validate exact address" }).click();
    await page.locator("#results li").first().waitFor();
    const matches = await page.locator("#results li strong").allTextContents();
    assert(
      matches.includes([sample.street, sample.house].filter(Boolean).join(" ")),
    );
    await page.getByLabel("House number").fill("unmatched-000");
    await page.getByRole("button", { name: "Validate exact address" }).click();
    await page.getByText("No matching address.", { exact: true }).waitFor();
    await page.setViewportSize({ width: 375, height: 760 });
    assert(
      await page.evaluate(
        () => document.documentElement.scrollWidth <= innerWidth,
      ),
    );
    assert.deepEqual(scriptErrors, []);
    console.log(
      "Browser passed search, both autocomplete fields, exact validation, no match and mobile layout.",
    );
  } finally {
    await browser.close();
  }
}
main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
