"use strict";

const assert = require("node:assert/strict");
const { readFile } = require("node:fs/promises");
const http = require("node:http");
const path = require("node:path");

const edition = { id: "d".repeat(64), effective_date: "20260102", code: "test", records: 15 };
const locales = [
    { id: "100", postcode: "9000", locality: "Demo-Ort", canton: "BE", supplement: "00", matched_name: "Demo-Ort" },
    { id: "101", postcode: "9000", locality: "Demo-Ort", canton: "VD", supplement: "01", matched_name: "Ville Démo" },
];
const streets = [
    { id: "200", street: "Example Lane", matched_name: "Rue Exemple" },
    { id: "201", street: "Example Lane", matched_name: "Example Lane" },
];
const houses = [
    { id: "300", house: "" }, { id: "301", house: "2" },
    { id: "302", house: "10" }, { id: "303", house: "12a" }, { id: "304", house: "12a" }, { id: "305", house: "A" },
];
const unique = { id: "102", postcode: "9011", locality: "Testhafen", canton: "ZH", supplement: "00", matched_name: "Testhafen" };
const address = { ...locales[1], street: streets[0].street, house: houses[3].house, id: houses[3].id };
const suggestions = (items, extra) => ({ edition, suggestions: items, truncated: false, ...extra });
const matches = (items) => ({ edition, addresses: items, outcome: ["none", "unique"][items.length] || "multiple", truncated: false });

function deferred() {
    let resolve;
    const promise = new Promise((done) => { resolve = done; });
    return { promise, resolve };
}

async function staticSite() {
    const files = new Map([
        ["/", ["index.html", "text/html"]],
        ["/directory.js", ["directory.js", "text/javascript"]],
        ["/directory.css", ["directory.css", "text/css"]],
    ]);
    const server = http.createServer(async (req, res) => {
        const entry = files.get(req.url);
        if (!entry) { res.writeHead(404).end(); return; }
        try {
            const body = await readFile(path.join(__dirname, "../service/web", entry[0]));
            res.writeHead(200, { "Content-Type": entry[1] }).end(body);
        } catch { res.writeHead(500).end(); }
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    return { base: "http://127.0.0.1:" + server.address().port, close: () => server.close() };
}

async function exerciseFixture(page, base, inspect = async () => {}) {
    const options = page.getByRole("option");
    const locality = page.getByRole("combobox", { name: "Postcode or locality" });
    const street = page.getByRole("combobox", { name: "Street" });
    const house = page.getByRole("combobox", { name: "House number" });
    const validate = page.getByRole("button", { name: "Validate address" });
    const failedRetry = deferred(), oldLookup = deferred(), oldValidation = deferred();
    const calls = [];
    let failEdition = true;
    let stallValidation = false;
    let validationOutcome = "unique";

    // Model a response already handed to a client transport when cancellation occurs.
    // The original signals still fire; late responses must also pass the UI identity check.
    await page.addInitScript(() => {
        const fetchOriginal = window.fetch;
        window.testAborted = [];
        window.fetch = (url, config) => {
            const request = new URL(url, location.href);
            if (request.searchParams.get("prefix") === "late" || request.pathname.endsWith("/selection")) {
                config.signal.addEventListener("abort", () => window.testAborted.push(request.pathname));
                return fetchOriginal(url, { ...config, signal: undefined });
            }
            return fetchOriginal(url, config);
        };
    });
    await page.route("**/api/v1/**", async (route) => {
        const url = new URL(route.request().url());
        const endpoint = url.pathname.split("/").pop();
        const q = Object.fromEntries(url.searchParams);
        calls.push({ endpoint, q });
        let body, status = 200;
        if (endpoint !== "edition") assert.equal(q.version, edition.id);
        if (endpoint === "edition") {
            if (calls.length === 2) await failedRetry.promise;
            if (failEdition) { status = 503; body = { error: "Test directory temporarily unavailable." }; }
            else body = edition;
        } else if (endpoint === "localities") {
            if (q.prefix === "late") { await oldLookup.promise; body = suggestions([unique]); }
            else if (q.prefix === "fail") { status = 503; body = { error: "Unable to load suggestions." }; }
            else if (q.prefix === "none") body = suggestions([]);
            else if (q.prefix === "9011") body = suggestions([unique], { auto_select: true });
            else body = suggestions(locales, { truncated: true, auto_select: false });
        } else if (endpoint === "streets") {
            assert(["100", "101", "102"].includes(q.locality_id));
            body = suggestions(q.prefix === "none" ? [] : streets);
        } else if (endpoint === "houses") {
            assert.equal(q.locality_id, "101"); assert(["200", "201"].includes(q.street_id));
            if (q.unnumbered === "true") {
                assert.equal(q.prefix, "");
                body = suggestions(q.street_id === "200" ? [houses[0], { id: "306", house: "" }] : []);
            } else body = suggestions(q.prefix ? houses.filter((row) => row.house.startsWith(q.prefix)) : houses);
        } else if (endpoint === "search") {
            assert.equal(q.locality_id, "101"); assert.equal(q.street_id, "200");
            body = { ...matches([address, { ...address, id: "304" }]), truncated: true };
        } else if (endpoint === "selection") {
            assert(["300", "303"].includes(q.house_id));
            assert.deepEqual(q, { locality_id: "101", street_id: "200", house_id: q.house_id, version: edition.id });
            if (stallValidation) await oldValidation.promise;
            if (validationOutcome === "error") { status = 503; body = { error: "Test validation service unavailable." }; }
            else body = matches(validationOutcome === "none" ? [] : [{ ...address, id: q.house_id, house: q.house_id === "300" ? "" : address.house }]);
        } else throw new Error("Unexpected fixture route " + endpoint);
        await route.fulfill({ status, json: body });
    });
    await page.goto(base);
    await page.getByText("Test directory temporarily unavailable.").waitFor();
    assert(await locality.isDisabled());
    await inspect("edition unavailable");
    const retry = page.getByRole("button", { name: "Retry connection" });
    await page.keyboard.press("Tab");
    await page.keyboard.press("Tab");
    assert(await retry.evaluate((button) => document.activeElement === button));
    await page.keyboard.press("Enter");
    await page.getByText("Loading edition…").waitFor();
    assert(await retry.isDisabled());
    assert(await retry.evaluate((button) => document.activeElement === button), "pending retry lost focus");
    await page.keyboard.press("Enter");
    failedRetry.resolve();
    await page.getByText("Test directory temporarily unavailable.").waitFor();
    assert.equal(calls.filter((c) => c.endpoint === "edition").length, 2);
    assert(await retry.evaluate((button) => document.activeElement === button), "failed retry lost focus");
    failEdition = false;
    await page.keyboard.press("Enter");
    await page.getByText("Effective 2026-01-02").waitFor();
    assert(await street.isDisabled()); assert(await house.isDisabled()); assert(await validate.isDisabled());

    assert(await locality.evaluate((input) => document.activeElement === input));
    await inspect("ready");
    await locality.fill("none");
    await page.locator(".popup-note:visible").getByText("No matches. Try another entry.").waitFor();
    assert.equal(await locality.getAttribute("aria-expanded"), "false");
    assert.equal(await page.getByRole("listbox").count(), 0);
    await inspect("no suggestions");
    await locality.fill("fail");
    await page.locator(".popup-note:visible").getByText("Unable to load suggestions.").waitFor();
    assert.equal(await locality.getAttribute("aria-expanded"), "false");
    assert.equal(await page.locator("#announcement").textContent(), "Unable to load suggestions.");
    await inspect("lookup error");
    const retryLookup = page.waitForRequest((r) => new URL(r.url()).searchParams.get("prefix") === "fail");
    await page.keyboard.press("ArrowDown");
    await retryLookup;
    await page.locator(".popup-note:visible").getByText("Unable to load suggestions.").waitFor();
    const oldStarted = page.waitForRequest((r) => new URL(r.url()).searchParams.get("prefix") === "late");
    await locality.fill("late");
    await oldStarted;
    await page.locator(".popup-note:visible").getByText("Loading suggestions…").waitFor();
    assert.equal(await locality.getAttribute("aria-expanded"), "false");
    await inspect("loading suggestions");
    await locality.fill("");
    await locality.pressSequentially("9000", { delay: 1 });
    await options.first().waitFor();
    assert.equal(await options.count(), 2);
    assert(!calls.some((c) => ["9", "90", "900"].includes(c.q.prefix)), "rapid typing must debounce intermediate prefixes");
    const late = page.waitForResponse((r) => new URL(r.url()).searchParams.get("prefix") === "late");
    oldLookup.resolve();
    await (await late).finished();
    await page.evaluate(() => new Promise(requestAnimationFrame));
    assert.equal(await options.count(), 2);
    assert(await options.nth(1).textContent().then((s) => s.includes("Ville Démo")));
    assert(await page.evaluate(() => window.testAborted.includes("/api/v1/localities")));
    assert(await street.isDisabled());

    await locality.press("ArrowDown");
    assert.equal(await locality.getAttribute("aria-expanded"), "true");
    assert.equal(await locality.getAttribute("aria-activedescendant"), "locality-option-0");
    assert.equal(await page.getByRole("option", { selected: true }).getAttribute("id"), "locality-option-0");
    await inspect("active suggestion");
    await locality.press("ArrowDown"); await locality.press("ArrowUp"); await locality.press("ArrowDown");
    await locality.press("Enter");
    assert.equal(await locality.getAttribute("aria-expanded"), "false");
    assert(!(await street.isDisabled())); assert(await house.isDisabled());
    await locality.press("Tab");
    await options.first().waitFor();
    assert(await street.evaluate((input) => input === document.activeElement));
    assert.equal(calls.filter((c) => c.endpoint === "streets").at(-1).q.prefix, "");
    await street.press("ArrowDown"); await street.press("Escape");
    assert.equal(await street.getAttribute("aria-activedescendant"), null);
    await street.press("ArrowDown"); await options.first().waitFor();
    await street.press("Tab");
    assert(await house.isDisabled());
    await street.fill("Example");
    await options.filter({ hasText: "Street ID 200" }).click();
    await page.getByRole("button", { name: "Search directory" }).click();
    await page.locator("#status").getByText(/Multiple matching addresses.*first 20/).waitFor();
    assert.match(await page.locator("#announcement").textContent(), /^Directory results\. Multiple matching/);
    assert.equal(await page.locator("#results li").count(), 2);
    await inspect("multiple results");

    await house.focus();
    await options.first().waitFor();
    assert.deepEqual(await options.locator("strong").allTextContents(), ["No house number", "2", "10", "12a", "12a", "A"]);
    await house.press("Tab");
    const noNumber = page.getByRole("button", { name: "Find unnumbered addresses" });
    assert(await noNumber.evaluate((el) => el === document.activeElement));
    await noNumber.press("Enter");
    await options.filter({ hasText: "Building ID 306" }).waitFor();
    assert.equal(await options.count(), 2);
    await house.press("ArrowDown"); await house.press("Enter");
    await validate.click(); await page.getByText("Address verified.", { exact: true }).waitFor();
    assert.equal(await page.locator("#results li small").textContent(), "Directory ID 300");
    await house.click();
    await options.filter({ hasText: "Building ID 303" }).click();
    await validate.click(); await page.getByText("Address verified.", { exact: true }).waitFor();
    assert.equal(await page.locator("#results li small").textContent(), "Directory ID 303");
    await inspect("verified");
    assert.equal(await page.locator("#announcement").textContent(), "Address validation. Address verified.");
    validationOutcome = "none"; await validate.click(); await page.getByText("Address not found.", { exact: true }).waitFor();
    validationOutcome = "error"; await validate.click(); await page.getByText("Test validation service unavailable.", { exact: true }).waitFor();
    assert.equal(await page.locator("#announcement").textContent(), "Address validation. Test validation service unavailable.");
    await inspect("validation error");
    validationOutcome = "unique"; stallValidation = true;
    const validationStarted = page.waitForRequest((r) => new URL(r.url()).pathname.endsWith("/selection"));
    await validate.click(); await validationStarted;
    assert.equal(await page.locator("#announcement").textContent(), "Address validation. Checking the directory…");
    await inspect("checking address");
    await street.fill("none");
    await page.locator(".popup-note:visible").getByText("No matches. Try another entry.").waitFor();
    assert.equal(await house.inputValue(), ""); assert(await house.isDisabled()); assert(await validate.isDisabled());
    const lateResult = page.waitForResponse((r) => new URL(r.url()).pathname.endsWith("/selection"));
    oldValidation.resolve(); await (await lateResult).finished();
    await page.evaluate(() => new Promise(requestAnimationFrame));
    assert(!(await page.locator("#result-panel").isVisible()));
    assert(await page.evaluate(() => window.testAborted.includes("/api/v1/selection")));

    await street.fill("Example"); await options.filter({ hasText: "Street ID 201" }).click();
    await noNumber.click();
    await page.locator(".popup-note:visible").getByText("No unnumbered addresses on this street.").waitFor();
    const retryBlank = page.waitForRequest((r) => new URL(r.url()).pathname.endsWith("/houses"));
    await page.keyboard.press("ArrowDown");
    assert.equal(new URL((await retryBlank).url()).searchParams.get("unnumbered"), "true");
    assert(await validate.isDisabled());

    await locality.fill("9011");
    await page.waitForFunction(() => document.querySelector("#locality").value === "9011 Testhafen");
    assert.equal(await street.inputValue(), ""); assert.equal(await house.inputValue(), "");
    assert(!(await street.isDisabled())); assert(await house.isDisabled());
    await page.getByRole("button", { name: "Reset" }).click();
    await page.getByText("Effective 2026-01-02").waitFor();
    assert.equal(await locality.inputValue(), ""); assert(await street.isDisabled()); assert(await house.isDisabled());
    assert(await locality.evaluate((el) => el === document.activeElement));
}

// Used for both touch scrolling and long-alias reflow, without a licensed delivery.
async function mobileFixture(page) {
    const many = Array.from({ length: 20 }, (_, i) => ({ ...locales[0], id: String(100 + i), postcode: String(8000 + i) }));
    const long = { ...locales[1], locality: "A".repeat(34), matched_name: "B".repeat(56) };
    await page.route("**/api/v1/**", (route) => {
        const url = new URL(route.request().url());
        if (url.pathname === "/api/v1/edition") return route.fulfill({ json: edition });
        assert.equal(url.pathname, "/api/v1/localities");
        assert.equal(url.searchParams.get("version"), edition.id);
        const prefix = url.searchParams.get("prefix");
        const items = prefix === "80" ? many : prefix === "B" ? [long] : [];
        return route.fulfill({ json: suggestions(items, { truncated: items === many }) });
    });
}

module.exports = { staticSite, exerciseFixture, mobileFixture };
