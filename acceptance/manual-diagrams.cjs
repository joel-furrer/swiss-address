"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs/promises");
const path = require("node:path");
const { chromium } = require(process.env.PLAYWRIGHT_DRIVER);

// Discover the figures in the built manual, including newly added diagram pages.
async function diagramPages(page, base) {
    const response = await page.request.get(new URL("sitemap.xml", base).href);
    assert(response.ok());
    const urls = await page.evaluate(xml => Array.from(
        new DOMParser().parseFromString(xml, "application/xml").querySelectorAll("url > loc"),
        node => node.textContent,
    ), await response.text());
    const prefix = new URL(base).pathname;
    const routes = [];
    for (const url of urls) {
        const pathname = new URL(url).pathname;
        assert(pathname.startsWith(prefix), pathname);
        const route = pathname.slice(prefix.length);
        const html = await page.request.get(new URL(route, base).href);
        assert(html.ok(), route);
        if ((await html.text()).includes('<figure class="diagram">')) routes.push(route);
    }
    assert(routes.length > 0, "No diagram pages in the manual sitemap");
    return routes;
}

function inspectFigure(figure) {
    const svg = figure.querySelector("svg");
    const shape = svg.querySelector(".node rect, .node path");
    const edge = svg.querySelector(".flowchart-link, .relationshipLine");
    const paper = getComputedStyle(figure).backgroundColor;
    const tint = getComputedStyle(shape).fill;
    const stroke = getComputedStyle(edge).stroke;
    const context = document.createElement("canvas").getContext("2d", { willReadFrequently: true });
    function luminance(...layers) {
        context.clearRect(0, 0, 1, 1);
        for (const paint of layers) {
            context.fillStyle = paint;
            context.fillRect(0, 0, 1, 1);
        }
        const channels = Array.from(context.getImageData(0, 0, 1, 1).data).slice(0, 3).map(value => {
            const s = value / 255;
            return s <= .04045 ? s / 12.92 : ((s + .055) / 1.055) ** 2.4;
        });
        return channels[0] * .2126 + channels[1] * .7152 + channels[2] * .0722;
    }
    function contrast(a, b) { return (Math.max(a, b) + .05) / (Math.min(a, b) + .05); }
    const scale = svg.getBoundingClientRect().width / svg.viewBox.baseVal.width;
    const labels = [...svg.querySelectorAll("tspan, .nodeLabel, foreignObject .edgeLabel")].filter(
        node => node.textContent.trim() && (node.childElementCount === 0 || node.matches("span.nodeLabel, span.edgeLabel")),
    );
    const sizes = [], ratios = [];
    for (const label of labels) {
        const style = getComputedStyle(label);
        const background = label.closest(".node") ? tint : paper;
        const ink = label instanceof SVGElement ? style.fill : style.color;
        sizes.push(parseFloat(style.fontSize) * scale);
        ratios.push(contrast(luminance(paper, background), luminance(paper, background, ink)));
    }
    return {
        title: figure.querySelector("figcaption strong").textContent,
        description: svg.querySelector("desc")?.textContent,
        accessibleTitle: svg.querySelector("title")?.textContent,
        labels: labels.length,
        size: Math.min(...sizes),
        contrast: Math.min(...ratios),
        lineContrast: contrast(luminance(paper), luminance(paper, stroke)),
        overflow: figure.scrollWidth - figure.clientWidth,
        paints: [paper, tint, stroke],
    };
}

async function exercise() {
    const base = new URL(process.argv[2]).href;
    const screenshots = process.argv[3];
    const browser = await chromium.launch({ executablePath: process.env.CHROMIUM, chromiumSandbox: true });
    try {
        const page = await browser.newPage({ colorScheme: "light" });
        const errors = [];
        page.on("pageerror", error => errors.push(error.message));
        const routes = await diagramPages(page, base);
        for (const width of [320, 390, 768, 1024, 1360, 1920]) {
            let total = 0, minimum = Infinity, textContrast = Infinity, lineContrast = Infinity;
            await page.setViewportSize({ width, height: 960 });
            for (const route of routes) {
                await page.emulateMedia({ colorScheme: "light" });
                await page.goto(new URL(route, base).href);
                await page.waitForFunction(() => [...document.querySelectorAll("figure.diagram")].every(
                    figure => figure.querySelector("svg") && !figure.querySelector("pre"),
                ));
                const figures = await page.locator("figure.diagram").all();
                assert(figures.length > 0, route);
                const svg = await figures[0].locator("svg").elementHandle();
                let previousPaints;
                for (const mode of ["light", "dark"]) {
                    await page.emulateMedia({ colorScheme: mode });
                    await page.waitForFunction(scheme => document.body.dataset.mdColorScheme === scheme,
                        mode === "dark" ? "slate" : "default");
                    assert(await svg.evaluate(node => node.isConnected), "Theme replaced the drawing");
                    assert.equal(await page.locator("figure.diagram svg").count(), figures.length);
                    assert.equal(await page.locator("svg .error-icon").count(), 0);
                    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), route);
                    const dir = screenshots && path.join(screenshots, width + "-" + mode);
                    if (dir) await fs.mkdir(dir, { recursive: true });
                    for (const [index, figure] of figures.entries()) {
                        const result = await figure.evaluate(inspectFigure);
                        const label = width + " " + mode + " " + result.title;
                        assert.equal(result.title, result.accessibleTitle, label);
                        assert(result.labels && result.description, label);
                        assert(result.size >= 14 && result.contrast >= 4.5 && result.lineContrast >= 3,
                            label + " " + JSON.stringify(result));
                        assert(result.overflow <= 1, label);
                        minimum = Math.min(minimum, result.size);
                        textContrast = Math.min(textContrast, result.contrast);
                        lineContrast = Math.min(lineContrast, result.lineContrast);
                        if (!index) {
                            if (previousPaints) assert(result.paints.every((paint, i) => paint !== previousPaints[i]), label);
                            previousPaints = result.paints;
                        }
                        if (dir) await figure.screenshot({
                            path: path.join(dir, result.title + ".png"),
                            style: "header.md-header { visibility: hidden }",
                        });
                    }
                }
                total += figures.length;
            }
            console.log(width, total + " diagrams in both palettes", "minimum px / text and line contrast",
                ...[minimum, textContrast, lineContrast].map(n => n.toFixed(2)));
        }
        await page.emulateMedia({ colorScheme: "light" });
        await page.goto(new URL(routes[0], base).href);
        const palette = page.locator('[data-md-component="palette"] input');
        for (let tabs = 0; tabs < 12 && !(await palette.first().evaluate(node => node === document.activeElement)); tabs++) {
            await page.keyboard.press("Tab");
        }
        assert(await palette.first().evaluate(node => node === document.activeElement), "Keyboard focus on system palette");
        for (const scheme of ["default", "slate", "default"]) {
            await page.keyboard.press("ArrowRight");
            await page.waitForFunction(value => document.body.dataset.mdColorScheme === value, scheme);
        }
        await page.setViewportSize({ width: 320, height: 850 });
        await page.locator('label.md-header__button[for="__drawer"]').click();
        assert(await page.locator("#__drawer").isChecked());
        const sidebar = page.locator(".md-sidebar--primary");
        // The drawer opens at the current section. Return to its parent menu first.
        await sidebar.locator("li.md-nav__item--active.md-nav__item--nested > nav > label.md-nav__title").last().click();
        const install = sidebar.locator("label.md-nav__link").filter({ hasText: /^\s*(Installation|Tutorials)\s*$/ });
        await install.click();
        // The RC1 manual predates the backend qualifier in the tutorial title.
        await sidebar.getByRole("link", { name: /^(Existing Db2 server|First (?:Db2 )?installation and first address)$/ }).click();
        await page.waitForURL(new URL("docs/guide/first-address/", base).href);
        assert.deepEqual(errors, []);
    } finally {
        await browser.close();
    }
}

exercise().catch(error => { console.error(error); process.exitCode = 1; });
