"use strict";

const assert = require("node:assert/strict");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);
const { staticSite, exerciseFixture, mobileFixture } = require("./browser-fixture.cjs");

async function scan(page, state) {
    const results = await page.evaluate(async () => {
        const { violations, incomplete, passes } = await axe.run({
            runOnly: { type: "tag", values: ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"] },
        });
        const summary = ({ id, nodes }) => ({ id, targets: nodes.map((n) => n.target) });
        return { violations: violations.map(summary), incomplete: incomplete.map(summary), passes: passes.length };
    });
    assert(results.passes > 0, "no applicable accessibility checks");
    assert.deepEqual(results.violations, [], state + ": " + JSON.stringify(results.violations));
    console.log(state, results.passes, "applicable rules passed, manual checks", JSON.stringify(results.incomplete));
    // The decorative arrow inherits the button's color. Some axe states
    // flag its transparent background for manual inspection.
    if (await page.locator("#validate").isEnabled()) {
        const colors = await page.locator("#validate").evaluate((button) =>
            [getComputedStyle(button.querySelector("span")).color, getComputedStyle(button).backgroundColor]);
        contrast(...colors, 4.5);
    }
    await checkLayout(page);
}

async function checkLayout(page) {
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "horizontal overflow");
    const small = await page.locator("button:visible, input:visible, [role=option]:visible").evaluateAll((items) =>
        items.filter((el) => {
            const rect = el.getBoundingClientRect();
            return rect.width < 24 || rect.height < 24;
        }).map((el) => el.id));
    assert.deepEqual(small, [], "small pointer targets");
}

// Extra checks for the demo's opaque sRGB borders, placeholder, indicator and text.
// See https://www.w3.org/TR/WCAG22/#dfn-relative-luminance
function contrast(foreground, background, minimum) {
    function luminance(color) {
        const rgb = /^rgb\((\d+), (\d+), (\d+)\)$/.exec(color);
        assert(rgb, "expected opaque sRGB, got " + color);
        const [r, g, b] = rgb.slice(1).map((channel) => {
            const c = Number(channel) / 255;
            return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
        });
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }
    const a = luminance(foreground), b = luminance(background);
    const ratio = (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    assert(ratio >= minimum, foreground + " against " + background + " measured " + ratio);
}

async function checkAccessibilityTree(page) {
    const session = await page.context().newCDPSession(page);
    try {
        const { nodes } = await session.send("Accessibility.getFullAXTree");
        const props = (node) => Object.fromEntries(node.properties.map((p) => [p.name, p.value]));
        const combo = props(nodes.find((n) => n.role.value === "combobox" && n.name.value === "Postcode or locality"));
        const selected = nodes.find((n) => n.role.value === "option" && props(n).selected.value);
        assert.match(selected.name.value, /Locality ID 101/);
        assert(combo.expanded.value && combo.focused.value);
        assert.equal(combo.activedescendant.relatedNodes[0].backendDOMNodeId, selected.backendDOMNodeId);
        const status = nodes.filter((n) => n.role.value === "status");
        assert.equal(status.length, 2, "edition and persistent form announcements");
        for (const node of status) {
            assert.equal(props(node).live.value, "polite");
            assert.equal(props(node).atomic.value, true);
        }
    } finally {
        await session.detach();
    }
}

async function reflow(page, base) {
    await mobileFixture(page);
    await page.goto(base);
    await page.getByText("Effective 2026-01-02").waitFor();
    await page.keyboard.press("Tab");
    await page.keyboard.press("Tab");
    await page.keyboard.type("B");
    const input = page.getByRole("combobox", { name: "Postcode or locality" });
    await page.getByRole("option").waitFor();
    await page.keyboard.press("ArrowDown");
    const active = page.getByRole("option", { selected: true });
    assert.equal(await active.getAttribute("id"), await input.getAttribute("aria-activedescendant"));
    await checkAccessibilityTree(page);
    const colors = await input.evaluate((input) => {
        const option = document.querySelector('[aria-selected="true"]');
        const style = getComputedStyle(input);
        return {
            focused: input === document.activeElement && input.matches(":focus-visible"),
            border: style.borderColor, ring: style.outlineColor, width: parseFloat(style.outlineWidth),
            background: style.backgroundColor, placeholder: getComputedStyle(input, "::placeholder").color,
            panel: getComputedStyle(input.closest(".search-panel")).backgroundColor,
            popup: getComputedStyle(option.closest(".popup")).borderColor,
            active: getComputedStyle(option).backgroundColor,
            title: getComputedStyle(option.querySelector("strong")).color,
            details: getComputedStyle(option.querySelector("small")).color,
        };
    });
    assert(colors.focused && colors.width > 0);
    contrast(colors.border, colors.background, 3);
    contrast(colors.popup, colors.panel, 3);
    contrast(colors.ring, colors.panel, 3);
    contrast(colors.placeholder, colors.background, 4.5);
    contrast(colors.title, colors.active, 4.5);
    contrast(colors.details, colors.active, 4.5);
    await checkLayout(page);
    const list = page.getByRole("listbox");
    assert(await list.evaluate((el) => el.scrollHeight > el.clientHeight));
    await page.keyboard.press("PageDown");
    assert(await list.evaluate((el) => el.scrollTop > 0));
    assert(await input.evaluate((el) => el === document.activeElement && el.getBoundingClientRect().bottom > 0));
    await page.keyboard.press("PageUp");
    assert.equal(await list.evaluate((el) => el.scrollTop), 0);
    await page.emulateMedia({ forcedColors: "active" });
    assert(await active.evaluate((el) => parseFloat(getComputedStyle(el).outlineWidth) > 0));
    await page.keyboard.press("Enter");
    assert.match(await page.locator("#locality-hint").textContent(), /B{56}/);
    await page.emulateMedia({ forcedColors: "none" });
    await checkLayout(page);
    await page.addStyleTag({ content: `
        html { font-size: 200% !important; }
        * { line-height: 1.5 !important; letter-spacing: .12em !important; word-spacing: .16em !important; }
        p { margin-bottom: 2em !important; }
    ` });
    await checkLayout(page);
    console.log("Long aliases, 320 CSS pixels, text spacing, target sizes, keyboard focus and forced colors passed.");
}

async function main() {
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM, chromiumSandbox: true });
    const site = await staticSite();
    const errors = [];
    try {
        const page = await browser.newPage();
        page.on("pageerror", (error) => errors.push(error.message));
        page.setDefaultTimeout(10000);
        await page.addInitScript({ path: process.argv[2] });
        await exerciseFixture(page, site.base, (state) => scan(page, state));
        await page.close();
        const narrow = await browser.newPage({ viewport: { width: 320, height: 256 } });
        narrow.on("pageerror", (error) => errors.push(error.message));
        narrow.setDefaultTimeout(10000);
        await reflow(narrow, site.base);
        assert.deepEqual(errors, []);
    } finally {
        await browser.close();
        site.close();
    }
}

main().catch((error) => { console.error(error); process.exitCode = 1; });
