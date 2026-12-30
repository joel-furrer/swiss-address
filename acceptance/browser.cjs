"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);
const { staticSite, exerciseFixture, mobileFixture } = require("./browser-fixture.cjs");

async function api(page, base, endpoint, params) {
    const response = await page.request.get(base + "/api/v1/" + endpoint, { params });
    assert.equal(response.status(), 200, endpoint + " response status");
    return response.json();
}

async function verifyLayout(page) {
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "horizontal overflow");
}

async function exerciseLive(page, base, postcode, screenshots) {
    const locality = page.getByRole("combobox", { name: "Postcode or locality" });
    const street = page.getByRole("combobox", { name: "Street" });
    const house = page.getByRole("combobox", { name: "House number" });
    const options = page.getByRole("option");
    const edition = await api(page, base, "edition", {});
    const version = edition.id;
    await page.goto(base);
    await page.locator("#edition").getByText(/^Effective /).waitFor();
    await verifyLayout(page);
    if (screenshots) {
        await fs.mkdir(screenshots, { recursive: true });
        await page.screenshot({ path: path.join(screenshots, "directory-desktop.png"), fullPage: true });
    }
    for (const prefix of ["80", "840", "8406", "Winterthur", "Wintertur"]) {
        const reply = page.waitForResponse((r) => {
            const u = new URL(r.url());
            return u.pathname === "/api/v1/localities" && u.searchParams.get("prefix") === prefix && u.searchParams.get("version") === version;
        }, { timeout: 17000 }); // Allow the UI's 15-second transport deadline to take effect.
        await locality.fill(prefix);
        const response = await reply;
        assert.equal(response.status(), 200, "live locality response for " + prefix);
        const payload = await response.json();
        assert.equal(payload.edition.id, version); assert(payload.suggestions.length > 0, "live locality input " + prefix);
        if (/^\d+$/.test(prefix)) assert(payload.suggestions.every((s) => s.postcode.startsWith(prefix)));
        else assert(payload.suggestions.some((s) => /winterthur/i.test(s.locality + " " + s.matched_name)));
        if (payload.auto_select) {
            assert.equal(payload.suggestions.length, 1); assert(!payload.truncated);
            await page.waitForFunction(() => !document.querySelector("#street").disabled);
        } else {
            await options.filter({ hasText: "Locality ID " + payload.suggestions[0].id }).first().waitFor();
            assert(await street.isDisabled()); assert.equal(await options.count(), payload.suggestions.length);
        }
    }

    // Choose records from this edition at runtime. No supplier address is written to disk or standard output.
    const localities = await api(page, base, "localities", { prefix: postcode, version });
    let sample;
    for (const place of localities.suggestions) {
        const roads = await api(page, base, "streets", { locality_id: place.id, prefix: "", version });
        for (const road of roads.suggestions) {
            const buildings = await api(page, base, "houses", { locality_id: place.id, street_id: road.id, prefix: "", version });
            if (buildings.suggestions.length) { sample = { place, road, building: buildings.suggestions[0] }; break; }
        }
        if (sample) break;
    }
    assert(sample, "no selectable address in the supplied test postcode");
    await locality.fill(postcode);
    if (!localities.auto_select) await options.filter({ hasText: new RegExp("Locality ID " + sample.place.id + "$") }).click();
    await page.waitForFunction(() => !document.querySelector("#street").disabled);
    await street.focus();
    await options.filter({ hasText: new RegExp("Street ID " + sample.road.id + "$") }).click();
    await page.getByRole("button", { name: "Search directory" }).click();
    await page.locator("#results li").first().waitFor();
    const scoped = await api(page, base, "search", { locality_id: sample.place.id, street_id: sample.road.id, version });
    assert.equal(await page.locator("#results li").count(), scoped.addresses.length);

    const blanks = await api(page, base, "houses", { locality_id: sample.place.id, street_id: sample.road.id, unnumbered: "true", version });
    await page.getByRole("button", { name: "Find unnumbered addresses" }).click();
    if (blanks.suggestions.length) {
        await options.filter({ hasText: new RegExp("Building ID " + blanks.suggestions[0].id + "$") }).click();
        await page.getByRole("button", { name: "Validate address" }).click();
        await page.getByText("Address verified.", { exact: true }).waitFor();
    } else {
        await page.locator(".popup-note:visible").getByText("No unnumbered addresses on this street.").waitFor();
    }
    await house.press("Escape");
    await house.click();
    await options.filter({ hasText: new RegExp("Building ID " + sample.building.id + "$") }).click();
    await page.getByRole("button", { name: "Validate address" }).click();
    await page.getByText("Address verified.", { exact: true }).waitFor();
    assert.equal(await page.locator("#results li small").textContent(), "Directory ID " + sample.building.id);
    await page.getByRole("button", { name: "Reset" }).click();
    await page.waitForFunction(() => document.querySelector("#locality").value === "" && document.querySelector("#street").disabled);
}

async function exerciseUnnumbered(page, base, caseIds) {
    const [locality_id, street_id, house_id] = caseIds;
    const { id: version } = await api(page, base, "edition", {});
    const selected = await api(page, base, "selection", { locality_id, street_id, house_id, version });
    assert.equal(selected.outcome, "unique");
    const address = selected.addresses[0];
    assert.equal(address.house, "");
    const places = await api(page, base, "localities", { prefix: address.postcode, version });
    const options = page.getByRole("option");
    await page.getByRole("combobox", { name: "Postcode or locality" }).fill(address.postcode);
    if (!places.auto_select) await options.filter({ hasText: new RegExp("Locality ID " + locality_id + "$") }).click();
    await page.getByRole("combobox", { name: "Street" }).fill(address.street);
    await options.filter({ hasText: new RegExp("Street ID " + street_id + "$") }).click();
    await page.getByRole("button", { name: "Find unnumbered addresses" }).click();
    await options.filter({ hasText: new RegExp("Building ID " + house_id + "$") }).click();
    assert.equal(await page.getByRole("combobox", { name: "House number" }).inputValue(), "No house number");
    await page.getByRole("button", { name: "Validate address" }).click();
    await page.getByText("Address verified.", { exact: true }).waitFor();
    assert.equal(await page.locator("#results li small").textContent(), "Directory ID " + house_id);
}

async function exerciseMobile(page, base, screenshots) {
    await page.goto(base);
    const locality = page.getByRole("combobox", { name: "Postcode or locality" });
    const list = page.getByRole("listbox", { name: "Postcode or locality suggestions" });
    await locality.tap();
    await locality.fill("80");
    await page.getByRole("option").first().waitFor();
    assert(await list.evaluate((el) => el.scrollHeight > el.clientHeight));
    const bounds = await list.boundingBox();
    const x = bounds.x + bounds.width / 2;
    const y = bounds.y + bounds.height * 0.85;
    // While the list is coasting, a tap can stop scrolling without selecting anything.
    await list.evaluate((el) => {
        el.addEventListener("scrollend", () => { el.dataset.settled = "true"; }, { once: true });
    });
    const cdp = await page.context().newCDPSession(page);
    try {
        await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y }] });
        for (let step = 1; step <= 8; step++) {
            await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x, y: y - bounds.height * 0.07 * step }] });
        }
        await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    } finally { await cdp.detach(); }
    await page.locator('#locality-options[data-settled="true"]').waitFor();
    assert(await list.evaluate((el) => el.scrollTop > 0));
    const visible = await list.evaluate((el) => {
        const bounds = el.getBoundingClientRect();
        return [...el.children].find((option) => {
            const r = option.getBoundingClientRect();
            return r.top >= bounds.top && r.bottom <= bounds.bottom;
        }).id;
    });
    const target = page.locator("#" + visible);
    const label = await target.locator("strong").textContent();
    const detail = await target.locator("small").textContent();
    await target.tap();
    assert.equal(await locality.inputValue(), label);
    assert.equal(await page.locator("#locality-hint").textContent(), detail);
    assert(!(await page.getByRole("combobox", { name: "Street" }).isDisabled()));
    await locality.fill("Musterhafen");
    await page.locator(".popup-note:visible").getByText("No matches. Try another entry.").waitFor();
    await verifyLayout(page);
    if (screenshots) await page.screenshot({ path: path.join(screenshots, "directory-mobile.png"), fullPage: true });
    await locality.press("Escape");
    await page.setViewportSize({ width: 320, height: 680 });
    await verifyLayout(page);
}

async function historicalScreenshot(page, base, output) {
    // A retained, invented fixture from db/test-live.py. Only the initial edition URL changes.
    const version = "a7680167e510b4f430dafb690b941fc2494ad2312276d1ba86dda32068e2a0f4";
    assert.equal((await api(page, base, "ready", {})).database, "CHADDRT");
    const edition = await api(page, base, "edition", { version });
    assert.equal(edition.id, version);
    assert.equal(edition.effective_date, "20440229");
    await page.route("**/api/v1/edition", (route) => route.continue({ url: base + "/api/v1/edition?version=" + version }));
    await page.goto(base);
    await page.getByText("Effective 2044-02-29").waitFor();
    const options = page.getByRole("option");
    await page.getByRole("combobox", { name: "Postcode or locality" }).fill("Village-école");
    await options.filter({ hasText: "Locality ID 11" }).click();
    await page.getByRole("combobox", { name: "Street" }).fill("Ancien Weg");
    await options.filter({ hasText: "Street ID 31" }).click();
    await page.getByRole("combobox", { name: "House number" }).fill("7b");
    await options.filter({ hasText: "Building ID 52" }).waitFor();
    assert.equal(await options.count(), 2);
    await options.filter({ hasText: "Building ID 52" }).click();
    const result = page.waitForResponse((r) => new URL(r.url()).pathname.endsWith("/selection"));
    await page.getByRole("button", { name: "Validate address" }).click();
    const response = await result;
    assert(response.ok());
    const q = Object.fromEntries(new URL(response.url()).searchParams);
    assert.deepEqual(q, { locality_id: "11", street_id: "31", house_id: "52", version });
    const data = await response.json();
    assert.equal(data.edition.id, version); assert.equal(data.addresses[0].id, "52");
    await page.getByText("Address verified.", { exact: true }).waitFor();
    assert.equal(await page.locator("#results li strong").textContent(), "Weg d’Épreuve 7b");
    assert.equal(await page.locator("#results li small").textContent(), "Directory ID 52");
    assert.equal(await page.locator("#preview-place").textContent(), "1234 Essaidorf");
    await fs.mkdir(path.dirname(output), { recursive: true });
    await page.screenshot({ path: output, fullPage: true });
}

async function main() {
    const args = process.argv.slice(2);
    const blankOption = args.indexOf("--blank-case");
    const caseIds = blankOption < 0 ? null : args.splice(blankOption).slice(1);
    if (caseIds) assert(caseIds.length === 3 && caseIds.every((id) => /^\d+$/.test(id)), "--blank-case needs locality, street and building IDs");
    const [base, postcode = "8001", screenshots] = args;
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM, chromiumSandbox: true, headless: true });
    const site = await staticSite();
    const errors = [];
    const page = async (mobile = false) => {
        const result = await browser.newPage({
            viewport: mobile ? { width: 390, height: 844 } : { width: 1360, height: 840 },
            isMobile: mobile, hasTouch: mobile,
        });
        result.setDefaultTimeout(10000);
        result.on("pageerror", (e) => errors.push(e.message));
        return result;
    };
    try {
        if (args[0] === "--historical-screenshot") {
            assert.equal(args.length, 3, "--historical-screenshot needs CHADDRT URL and output PNG");
            const example = await page();
            await historicalScreenshot(example, args[1].replace(/\/$/, ""), args[2]);
            await example.close();
            assert.deepEqual(errors, []);
            console.log("Captured a real CHADDRT validation of the invented historical building.");
            return;
        }
        const fixture = await page();
        await exerciseFixture(fixture, site.base);
        await fixture.close();
        console.log("Browser fixtures passed identity, keyboard, cancellation, late response, error and reset scenarios.");
        const touch = await page(true);
        await mobileFixture(touch);
        await exerciseMobile(touch, site.base);
        await touch.close();
        console.log("Synthetic mobile scrolling, tap selection and reflow passed.");
        if (base) {
            const live = await page();
            await exerciseLive(live, base, postcode, screenshots);
            if (caseIds) {
                await exerciseUnnumbered(live, base, caseIds);
                console.log("Live browser selected and verified the supplied unnumbered building.");
            }
            await live.close();
            const mobile = await page(true);
            await exerciseMobile(mobile, base, screenshots);
            await mobile.close();
            console.log("Live browser passed locality, scoped streets and houses, lookup, final validation and responsive layouts.");
        }
        assert.deepEqual(errors, []);
    } finally {
        await browser.close();
        site.close();
    }
}
main().catch((error) => { console.error(error.message); process.exitCode = 1; });
