"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);
const { staticSite, exerciseFixture } = require("./browser-fixture.cjs");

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
        const payload = await api(page, base, "localities", { prefix, version });
        assert.equal(payload.edition.id, version); assert(payload.suggestions.length > 0, "live locality input " + prefix);
        if (/^\d+$/.test(prefix)) assert(payload.suggestions.every((s) => s.postcode.startsWith(prefix)));
        else assert(payload.suggestions.some((s) => /winterthur/i.test(s.locality + " " + s.matched_name)));
        await locality.fill(prefix);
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
    const cdp = await page.context().newCDPSession(page);
    try {
        await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x, y }] });
        for (let step = 1; step <= 8; step++) {
            await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x, y: y - bounds.height * 0.07 * step }] });
        }
        await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    } finally { await cdp.detach(); }
    await page.waitForFunction(() => document.querySelector("#locality-options").scrollTop > 0);
    const visible = await list.evaluate((el) => {
        const bounds = el.getBoundingClientRect();
        return [...el.children].find((option) => {
            const r = option.getBoundingClientRect();
            return r.top >= bounds.top && r.bottom <= bounds.bottom;
        }).id;
    });
    await page.locator("#" + visible).tap();
    assert(!(await page.getByRole("combobox", { name: "Street" }).isDisabled()));
    await locality.fill("Musterhafen");
    await page.locator(".popup-note:visible").getByText("No matches. Try another entry.").waitFor();
    await verifyLayout(page);
    if (screenshots) await page.screenshot({ path: path.join(screenshots, "directory-mobile.png"), fullPage: true });
    await locality.press("Escape");
    await page.setViewportSize({ width: 320, height: 680 });
    await verifyLayout(page);
}

async function main() {
    const [base, postcode = "8001", screenshots] = process.argv.slice(2);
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
        const fixture = await page();
        await exerciseFixture(fixture, site.base);
        await fixture.close();
        console.log("Browser fixtures passed identity, keyboard, cancellation, late response, error and reset scenarios.");
        if (base) {
            const live = await page();
            await exerciseLive(live, base, postcode, screenshots);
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
