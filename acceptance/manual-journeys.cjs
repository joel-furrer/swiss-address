"use strict";

const assert = require("node:assert/strict");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);

// Run against the assembled Pages tree. Keep the browser independent of GitHub login.
async function checkPanel(page) {
    await page.waitForFunction(() => {
        const active = document.activeElement;
        const rect = active.getBoundingClientRect();
        return active.matches(".md-nav__title") && active.contains(
            document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2),
        );
    });
    assert.equal(await page.locator(".md-sidebar--primary .md-sidebar__scrollwrap").evaluate(el => el.scrollLeft), 0);
}

async function exercise(browser, base, width) {
    const page = await browser.newPage({
        viewport: { width, height: 844 }, reducedMotion: width === 390 ? "no-preference" : "reduce", colorScheme: "light",
    });
    const errors = [];
    page.on("pageerror", error => errors.push(error.message));
    const home = new URL("development/", base);
    await page.goto(base);
    await page.getByRole("link", { name: "Development manual" }).click();
    await page.waitForURL(home.href);
    const menu = page.locator(".version-nav summary");
    assert.match(await menu.innerText(), /Unreleased/);
    if (width === 320) {
        const trigger = page.getByRole("button", { name: "Menu", exact: true });
        await trigger.focus();
        await page.keyboard.press("Enter");
        const install = page.getByRole("button", { name: "Installation", exact: true });
        for (let i = 0; i < 8 && !await install.evaluate(el => el === document.activeElement); i++) {
            await page.keyboard.press("Tab");
        }
        assert(await install.evaluate(el => el === document.activeElement));
        await page.keyboard.press("Enter");
        await checkPanel(page);
        await page.keyboard.press("Tab");
        assert.match(await page.locator(":focus").innerText(), /sample directory/);
        await page.keyboard.press("Escape");
        assert(await trigger.evaluate(el => el === document.activeElement));
        await menu.focus();
        await page.keyboard.press("Tab");
        assert(await page.locator(":focus").evaluate(el =>
            !el.closest(".md-sidebar") && el.getBoundingClientRect().x >= 0));
    }

    const routes = [
        ["Try sample data", "docs/guide/try/"],
        ["Make an API request", "docs/api/"],
        ["SQLite on NixOS", "docs/guide/sqlite/"],
        ["Local server", "docs/guide/postgres/"],
        ["Existing server", "docs/guide/postgres-remote/"],
        ["Connect to Db2", "docs/guide/first-address/"],
        ["Standalone guest", "examples/greenfield/"],
        ["obtain and import the authorized ZIP", "docs/guide/datasets/"],
        ["Configure a reader", "docs/product/"],
        ["Back up or upgrade", "docs/guide/maintenance/"],
        ["Troubleshoot a failure", "docs/guide/troubleshooting/"],
        ["Contribute", "docs/guide/development/"],
    ];
    for (const [name, route] of routes) {
        await page.locator("article").getByRole("link", { name, exact: true }).click();
        await page.waitForURL(new URL(route, home).href);
        assert.equal(await page.locator("article h1").count(), 1, route);
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), route);
        if (width === 390 && route === "docs/guide/try/") {
            await page.getByRole("button", { name: "Menu", exact: true }).focus();
            await page.keyboard.press("Enter");
            await checkPanel(page);
            await page.keyboard.press("Tab");
            await page.keyboard.press("Enter");
            await checkPanel(page);
            assert.equal(await page.locator(":focus").getAttribute("for"), "__toc");
            await page.keyboard.press("Escape");
            await page.setViewportSize({ width: 1000, height: 844 });
            await page.getByRole("button", { name: "Menu", exact: true }).focus();
            await page.keyboard.press("Enter");
            await checkPanel(page);
            await page.keyboard.press("Tab");
            assert.match(await page.locator(":focus").innerText(), /sample directory/);
            await page.keyboard.press("Tab");
            await page.setViewportSize({ width, height: 844 });
            await checkPanel(page);
            await page.keyboard.press("Escape");
            await page.getByRole("button", { name: "Menu", exact: true }).focus();
            await page.keyboard.press("Enter");
            await checkPanel(page);
            await page.keyboard.press("Tab");
            await page.keyboard.press("Enter");
            await checkPanel(page);
            assert.equal(await page.locator(":focus").getAttribute("for"), "__toc");
            await page.setViewportSize({ width: 1000, height: 844 });
            await page.waitForFunction(() => document.activeElement.htmlFor !== "__toc");
            await checkPanel(page);
            await page.keyboard.press("Escape");
            await page.setViewportSize({ width, height: 844 });
        }
        if (width === 390 && route === "docs/guide/first-address/") {
            await page.getByRole("button", { name: "Menu", exact: true }).click();
            const drawer = page.locator(".md-sidebar--primary");
            await drawer.locator('label[for="__toc"].md-nav__link').click();
            await drawer.getByRole("link", { name: "Check the software and host" }).click();
            await page.waitForURL(new URL(route + "#check-the-software-and-host", home).href);
            await page.goBack();
        }
        await page.goBack();
    }

    await page.locator("article").getByRole("link", { name: "Make an API request" }).click();
    await menu.focus();
    await page.keyboard.press("Enter");
    await page.locator(".version-nav").getByText(/Current stable/).click();
    assert(page.url().endsWith("/docs/api/") && !page.url().includes("/development/"));
    await menu.click();
    await page.locator(".version-nav a").getByText(/Development/).click();
    await page.waitForURL(new URL("docs/api/", home).href);
    assert(await page.locator("article pre").count() > 0);
    if (width === 1440) {
        const input = page.locator('[data-md-component="search-query"]');
        await input.click();
        for (const [query, path] of [
            ["SQLite NixOS", "docs/guide/sqlite/"], ["OpenAPI", "docs/api/"],
            ["HTTP 503", "docs/guide/troubleshooting/"], ["backup restore", "docs/guide/maintenance/"],
            ["Db2 TLS", "docs/guide/db2-client/"], ["SWISS_ADDRESS_HISTORICAL_READS", "docs/product/"],
        ]) {
            await input.press("Control+a");
            await input.press("Backspace");
            await input.pressSequentially(query);
            await page.waitForFunction(expected => Array.from(
                document.querySelectorAll(".md-search-result__item"), el => el.querySelector("a").href,
            ).slice(0, 3).some(url => url.startsWith(expected)), new URL(path, home).href);
        }
    }
    assert.deepEqual(errors, []);
    await page.close();
    console.log(width, "px", routes.length, "home links and version round trip passed");
}

(async () => {
    const base = new URL(process.argv[2]).href;
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM, chromiumSandbox: true });
    try {
        for (const width of [320, 390, 1440]) await exercise(browser, base, width);
    } finally {
        await browser.close();
    }
})().catch(error => { console.error(error); process.exitCode = 1; });
