"use strict";

// Only fixed markers, versions, booleans and numeric results go to the job log.
// Playwright launch errors can include command lines, paths and environment data.
const fs = require("node:fs");
const { spawnSync } = require("node:child_process");
const report = (line) => fs.writeSync(3, line + "\n");

function diagnose(message) {
    const signals = [
        "No usable sandbox", "Failed to move to new namespace", "Operation not permitted",
        "No space left on device", "Permission denied", "zygote_host_impl_linux", "SUID sandbox helper", "Socket path too long",
        "Failed to create a ProcessSingleton", "error while loading shared libraries", "Cannot find module",
        "Missing success marker", "Unsafe scratch permissions", "Browser still connected", "ENOENT", "EACCES", "EADDRINUSE", "ECONNREFUSED", "SIGABRT", "SIGSEGV",
        "Target page, context or browser has been closed", "Timeout", "AssertionError",
        "Expected values to be strictly equal", "Expected values to be strictly deep-equal",
        "The expression evaluated to a falsy value", "Unexpected fixture route", "rapid typing must debounce",
    ];
    for (const signal of signals) {
        if (message.includes(signal)) report("Diagnostic match: " + signal);
    }
}

async function stage(name, run) {
    report("Starting " + name);
    try {
        const result = await run();
        report("Passed " + name);
        return result;
    } catch (error) {
        report("Failed " + name);
        diagnose(error.message);
        throw error;
    }
}

function namespaces() {
    for (const path of ["/sys/module/apparmor/parameters/enabled",
        "/proc/sys/kernel/apparmor_restrict_unprivileged_userns", "/proc/sys/kernel/unprivileged_userns_clone"]) {
        let value;
        try { value = fs.readFileSync(path, "utf8").trim(); } catch { value = ""; }
        report(path + " = " + (/^[YN01]$/.test(value) ? value : "unknown"));
    }
    // This child does not change host policy. Chromium's own sandbox status is decisive.
    const child = spawnSync("unshare", ["--user", "--map-root-user", "--net", "true"], { encoding: "utf8" });
    report("User and network namespace probe exit " + child.status);
    if (child.status !== 0) diagnose(child.stderr || child.error?.message || "");
}

async function main() {
    const { chromium } = await stage("Playwright runtime", () => require(process.env.PLAYWRIGHT_DRIVER));
    report("Node " + process.version + ", Playwright " + require(process.env.PLAYWRIGHT_DRIVER + "/package.json").version);
    namespaces();
    // Chrome puts a Unix socket under TMPDIR. Long runner paths can exceed sun_path.
    const tmp = await stage("private temporary directory", () => fs.mkdtempSync("/tmp/sa."));
    try {
        if ((fs.statSync(tmp).mode & 0o777) !== 0o700) throw new Error("Unsafe scratch permissions");
        Object.assign(process.env, { TMPDIR: tmp, TMP: tmp, TEMP: tmp });
        report("Private directory length " + tmp.length);
        const browser = await stage("Chromium launch", () => chromium.launch({
            executablePath: process.env.CHROMIUM, chromiumSandbox: true, headless: true,
        }));
        try {
            await stage("Chromium sandbox verification", async () => {
                const page = await browser.newPage();
                await page.goto("chrome://sandbox");
                const status = await page.locator("body").innerText();
                const seccomp = /Seccomp-BPF sandbox\s+Yes/.test(status);
                const isolated = /PID namespaces\s+Yes/.test(status) && /Network namespaces\s+Yes/.test(status);
                report(`Chromium ${browser.version()}, seccomp=${seccomp}, namespaces=${isolated}`);
                if (!seccomp || !isolated || !status.includes("You are adequately sandboxed.")) {
                    throw new Error("Incomplete sandbox");
                }
            });
        } finally {
            await stage("probe cleanup", async () => {
                await browser.close();
                if (browser.isConnected()) throw new Error("Browser still connected");
            });
        }
        await stage("synthetic fixtures and browser shutdown", () => {
            const test = spawnSync(process.execPath, ["acceptance/browser.cjs"], { encoding: "utf8" });
            report(`Fixture exit ${test.status}, signal ${test.signal}`);
            if (test.error) throw test.error;
            if (test.status !== 0) throw new Error(test.stderr);
            if (!test.stdout.includes("Browser fixtures passed identity, keyboard, cancellation, late response, error and reset scenarios.")) {
                throw new Error("Missing success marker");
            }
        });
    } finally {
        await stage("temporary directory cleanup", () => fs.rmSync(tmp, { recursive: true }));
    }
}

main().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});
