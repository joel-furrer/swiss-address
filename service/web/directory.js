"use strict";

const byId = (id) => document.getElementById(id);
const stages = ["locality", "street", "house"];
const definitions = {
    locality: { label: "Postcode or locality", endpoint: "localities", placeholder: "e.g. 8406 or Winterthur", max: 80 },
    street: { label: "Street", endpoint: "streets", placeholder: "Choose or type a street", max: 100 },
    house: { label: "House number", endpoint: "houses", placeholder: "Choose or type a house number", max: 24 },
};
const fields = {};
const selected = { locality: null, street: null, house: null };
let edition;
let editionRequest;
let resultRequest;
let menu;

function announce(message) {
    byId("announcement").textContent = message;
}

async function request(endpoint, parameters, controller) {
    const query = new URLSearchParams(parameters);
    if (endpoint !== "edition") query.set("version", edition.id);
    const url = "/api/v1/" + endpoint + (query.size ? "?" + query : "");
    const response = await fetch(url, {
        signal: AbortSignal.any([controller.signal, AbortSignal.timeout(15000)]),
    });
    if (!response.ok) {
        const body = await response.json().catch(() => ({}));
        throw new Error(typeof body.error === "string" ? body.error : "The directory request failed. Please try again.");
    }
    const data = await response.json();
    if (endpoint !== "edition" && data.edition?.id !== query.get("version")) {
        throw new Error("The directory edition changed. Reset the form and try again.");
    }
    return data;
}

function errorMessage(error) {
    if (error.name === "TimeoutError") return "The request timed out. Please try again.";
    if (error instanceof TypeError) return "Could not reach the directory. Check your connection and try again.";
    return error.message;
}

function optionName(stage, item) {
    if (stage === "locality") return item.postcode + " " + item.locality;
    if (stage === "street") return item.street;
    return item.house || "No house number";
}

function optionDetail(stage, item) {
    const details = [];
    if (stage === "locality") {
        if (item.canton) details.push(item.canton);
        if (item.supplement) details.push("Postal supplement " + item.supplement);
    }
    const canonical = stage === "locality" ? item.locality : item.street;
    if (item.matched_name && item.matched_name !== canonical) {
        details.push("Also listed as " + item.matched_name);
    }
    const label = { locality: "Locality", street: "Street", house: "Building" }[stage];
    details.push(label + " ID " + item.id);
    return details.join(" · ");
}

function refreshForm() {
    const { locality, street, house } = selected;
    fields.locality.input.disabled = !edition;
    fields.street.input.disabled = !locality;
    fields.house.input.disabled = !street;
    byId("unnumbered").hidden = !street;
    fields.street.input.placeholder = locality ? definitions.street.placeholder : "Select a locality first";
    fields.house.input.placeholder = street ? definitions.house.placeholder : "Select a street first";
    for (const stage of stages) {
        fields[stage].hint.textContent = selected[stage] ? optionDetail(stage, selected[stage]) : "";
        fields[stage].hint.hidden = !selected[stage];
    }
    byId("validate").disabled = !house;
    const unfinished = (!street && fields.street.input.value.trim()) || (!house && fields.house.input.value.trim());
    byId("search").disabled = !locality || Boolean(unfinished) || Boolean(house);
    byId("preview").classList.toggle("empty", !locality);
    const place = locality ? optionName("locality", locality) : "";
    byId("preview-street").textContent = street
        ? [street.street, house?.house].filter(Boolean).join(" ")
        : place || "No address selected";
    byId("preview-place").textContent = street ? place
        : locality ? "Choose a street to continue." : "Choose a postcode or locality to begin.";
}

function clearResults() {
    resultRequest?.abort();
    resultRequest = null;
    byId("result-panel").hidden = true;
    byId("results").replaceChildren();
    byId("status").textContent = "";
}

function clearFrom(stage) {
    const start = stages.indexOf(stage);
    for (const key of stages.slice(start)) {
        selected[key] = null;
        if (key !== stage) fields[key].input.value = "";
    }
    clearResults();
    refreshForm();
}

function closeMenu() {
    if (!menu) return;
    clearTimeout(menu.timer);
    menu.controller.abort();
    const field = fields[menu.stage];
    field.popup.hidden = true;
    field.options.replaceChildren();
    field.input.setAttribute("aria-expanded", "false");
    field.input.removeAttribute("aria-activedescendant");
    menu = null;
}

function choose(stage, item) {
    closeMenu();
    clearFrom(stage);
    selected[stage] = item;
    fields[stage].input.value = optionName(stage, item);
    refreshForm();
    const next = { locality: "Street is available.", street: "House number is available.", house: "Ready to validate." };
    announce(optionName(stage, item) + " selected. " + next[stage]);
}

function highlight(index) {
    if (!menu?.items.length) return;
    const field = fields[menu.stage];
    if (menu.index >= 0) field.options.children[menu.index].setAttribute("aria-selected", "false");
    menu.index = Math.max(0, Math.min(index, menu.items.length - 1));
    const active = field.options.children[menu.index];
    active.setAttribute("aria-selected", "true");
    field.input.setAttribute("aria-activedescendant", active.id);
    active.scrollIntoView({ block: "nearest" });
}

function note(field, message) {
    // Loading, errors and empty results are messages, not expanded listboxes.
    const expanded = field.options.childElementCount > 0;
    field.input.setAttribute("aria-expanded", String(expanded));
    field.options.hidden = !expanded;
    field.popup.classList.toggle("inline-message", !expanded);
    field.note.textContent = message;
    field.note.hidden = !message;
}

function openMenu(stage, { delay = 0, direction = 0, unnumbered = false } = {}) {
    closeMenu();
    const field = fields[stage];
    const current = selected[stage];
    const prefix = current ? (stage === "locality" ? current.postcode : "") : field.input.value.trim();
    if (field.input.disabled || (stage === "locality" && !prefix)) return;
    const parameters = { prefix };
    if (stage !== "locality") parameters.locality_id = selected.locality.id;
    if (stage === "house") parameters.street_id = selected.street.id;
    if (unnumbered) parameters.unnumbered = "true";

    const pending = {
        stage, direction, unnumbered, controller: new AbortController(),
        index: -1, items: [], timer: null, loading: true,
    };
    menu = pending;
    field.popup.hidden = false;
    const loading = unnumbered ? "Loading unnumbered addresses…" : "Loading suggestions…";
    note(field, loading);
    pending.timer = setTimeout(async () => {
        announce(loading);
        try {
            const data = await request(definitions[stage].endpoint, parameters, pending.controller);
            if (menu !== pending) return;
            pending.items = data.suggestions;
            if (stage === "locality" && !current && /^[1-9][0-9]{3}$/.test(prefix) && data.auto_select === true &&
                !data.truncated && pending.items.length === 1 && pending.items[0].postcode === prefix) {
                choose(stage, pending.items[0]);
                return;
            }
            const entries = pending.items.map((item, index) => {
                const option = document.createElement("li");
                option.className = "option";
                option.id = stage + "-option-" + index;
                option.setAttribute("role", "option");
                option.setAttribute("aria-selected", "false");
                const title = document.createElement("strong");
                title.textContent = optionName(stage, item);
                const detail = document.createElement("small");
                detail.textContent = optionDetail(stage, item);
                option.append(title, detail);
                option.addEventListener("pointerdown", (event) => event.preventDefault());
                option.addEventListener("click", () => { if (menu === pending) choose(stage, item); });
                return option;
            });
            field.options.replaceChildren(...entries);
            let message = "";
            if (!entries.length) message = unnumbered ? "No unnumbered addresses on this street." : "No matches. Try another entry.";
            else if (data.truncated) message = "More matches available. Type more to narrow the list.";
            else if (unnumbered) message = "Choose the building to validate.";
            note(field, message);
            announce(entries.length ? entries.length + " suggestions. " + message : message);
            if (pending.direction) highlight(pending.direction > 0 ? 0 : entries.length - 1);
        } catch (error) {
            if (menu !== pending) return;
            const message = errorMessage(error);
            note(field, message);
            announce(message);
        } finally {
            pending.loading = false;
        }
    }, delay);
}

function createField(stage) {
    const definition = definitions[stage];
    const fragment = byId("field-template").content.cloneNode(true);
    const label = fragment.querySelector("label");
    const input = fragment.querySelector("input");
    const hint = fragment.querySelector(".hint");
    const popup = fragment.querySelector(".popup");
    const options = fragment.querySelector(".options");
    const message = fragment.querySelector(".popup-note");
    input.id = stage;
    label.htmlFor = stage;
    label.textContent = definition.label;
    input.placeholder = definition.placeholder;
    input.maxLength = definition.max;
    options.id = stage + "-options";
    options.setAttribute("aria-label", definition.label + " suggestions");
    hint.id = stage + "-hint";
    input.setAttribute("aria-controls", options.id);
    input.setAttribute("aria-describedby", hint.id + " keyboard-help");
    fields[stage] = { input, options, hint, popup, note: message };
    if (stage === "house") {
        const action = document.createElement("button");
        action.type = "button";
        action.id = "unnumbered";
        action.className = "unnumbered";
        action.hidden = true;
        action.textContent = "Find unnumbered addresses";
        action.setAttribute("aria-haspopup", "listbox");
        action.setAttribute("aria-controls", options.id);
        action.addEventListener("click", () => {
            input.value = "";
            clearFrom("house");
            input.focus();
            openMenu("house", { unnumbered: true });
        });
        fragment.firstElementChild.append(action);
    }
    byId("fields").append(fragment);
    input.addEventListener("input", (event) => {
        closeMenu();
        clearFrom(stage);
        announce("");
        if (!event.isComposing) openMenu(stage, { delay: 180 });
    });
    input.addEventListener("compositionend", () => openMenu(stage, { delay: 180 }));
    input.addEventListener("focus", () => { if (!selected[stage]) openMenu(stage); });
    input.addEventListener("click", () => {
        if (!menu?.loading && !menu?.items.length) openMenu(stage, { unnumbered: menu?.unnumbered });
    });
    input.addEventListener("blur", () => { if (menu?.stage === stage) closeMenu(); });
    input.addEventListener("keydown", (event) => {
        if (event.isComposing) return;
        if (event.key === "ArrowDown" || event.key === "ArrowUp") {
            event.preventDefault();
            const direction = event.key === "ArrowDown" ? 1 : -1;
            if (menu?.loading) menu.direction = direction;
            else if (!menu?.items.length) openMenu(stage, { direction, unnumbered: menu?.unnumbered });
            else highlight(menu.index < 0 ? (direction > 0 ? 0 : menu.items.length - 1) : menu.index + direction);
        } else if (menu?.index >= 0 && (event.key === "PageDown" || event.key === "PageUp")) {
            // At high zoom a single alias can be taller than the listbox.
            // Read its details without losing focus or changing the selected ID.
            const item = options.children[menu.index].getBoundingClientRect();
            const list = options.getBoundingClientRect();
            if (item.height > list.height) {
                event.preventDefault();
                const step = list.height * 0.8;
                if (event.key === "PageDown") options.scrollTop += Math.min(step, Math.max(0, item.bottom - list.bottom));
                else options.scrollTop -= Math.min(step, Math.max(0, list.top - item.top));
            }
        } else if (event.key === "Enter") {
            event.preventDefault();
            if (menu?.index >= 0) choose(stage, menu.items[menu.index]);
        } else if (event.key === "Escape" && menu) {
            event.preventDefault();
            closeMenu();
            announce("Suggestions closed.");
        } else if (event.key === "Tab") {
            closeMenu();
        }
    });
}

function resultStatus(message) {
    byId("status").textContent = message;
    // The results panel was hidden before submission. Announce through the
    // persistent live region so even a fast response has a registered target.
    announce(byId("results-title").textContent + ". " + message);
}

function renderResults(data, exact) {
    const messages = exact
        ? { none: "Address not found.", unique: "Address verified.", multiple: "Multiple matching addresses." }
        : { none: "No matching addresses.", unique: "One matching address.", multiple: "Multiple matching addresses." };
    const narrow = selected.street ? "Choose a house number to validate a specific address." : "Choose a street to narrow the search.";
    resultStatus(messages[data.outcome] + (data.truncated ? " Showing the first 20. " + narrow : ""));
    const entries = data.addresses.map((row) => {
        const li = document.createElement("li");
        const name = document.createElement("strong");
        name.textContent = [row.street, row.house].filter(Boolean).join(" ");
        const id = document.createElement("small");
        id.textContent = "Directory ID " + row.id;
        const line = document.createElement("div");
        line.append(name, id);
        const place = document.createElement("span");
        place.textContent = [row.postcode + " " + row.locality, row.canton].filter(Boolean).join(" · ");
        li.append(line, place);
        return li;
    });
    byId("results").replaceChildren(...entries);
}

byId("lookup").addEventListener("submit", async (event) => {
    event.preventDefault();
    const exact = event.submitter?.value === "selection";
    if (!selected.locality || (exact && !selected.house)) return;
    closeMenu();
    clearResults();
    const pending = new AbortController();
    resultRequest = pending;
    const parameters = { locality_id: selected.locality.id };
    if (selected.street) parameters.street_id = selected.street.id;
    if (exact) parameters.house_id = selected.house.id;
    byId("result-panel").hidden = false;
    byId("results-title").textContent = exact ? "Address validation" : "Directory results";
    resultStatus("Checking the directory…");
    try {
        const data = await request(exact ? "selection" : "search", parameters, pending);
        if (resultRequest === pending) renderResults(data, exact);
    } catch (error) {
        if (resultRequest === pending) resultStatus(errorMessage(error));
    }
});

async function reset(focus) {
    closeMenu();
    clearFrom("locality");
    fields.locality.input.value = "";
    edition = null;
    editionRequest?.abort();
    const pending = new AbortController();
    editionRequest = pending;
    refreshForm();
    byId("edition").textContent = "Loading edition…";
    byId("records").textContent = "";
    const retry = byId("reload");
    // Keep a focused retry button in the tab order until recovery succeeds.
    retry.setAttribute("aria-disabled", "true");
    announce("");
    try {
        const data = await request("edition", {}, pending);
        if (editionRequest !== pending) return;
        const date = /^(\d{4})(\d{2})(\d{2})$/.exec(data.effective_date);
        if (!date || !data.id) throw new Error("Invalid directory edition. Retry the connection.");
        edition = data;
        byId("edition").textContent = "Effective " + date.slice(1).join("-");
        byId("records").textContent = new Intl.NumberFormat("en-CH").format(data.records) + " source records";
        refreshForm();
        if (focus && (document.activeElement === byId("reset") || document.activeElement === retry)) {
            fields.locality.input.focus();
        }
        retry.hidden = true;
    } catch (error) {
        if (editionRequest !== pending) return;
        byId("edition").textContent = errorMessage(error);
        retry.removeAttribute("aria-disabled");
        retry.hidden = false;
    }
}

for (const stage of stages) createField(stage);
byId("reset").addEventListener("click", () => reset(true));
byId("reload").addEventListener("click", (event) => {
    if (event.currentTarget.getAttribute("aria-disabled") !== "true") reset(true);
});
reset(false);
