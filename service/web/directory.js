"use strict";
const el = (id) => document.getElementById(id);
const form = el("lookup");
let version = "";
let submitSequence = 0;
async function request(endpoint, parameters, signal) {
  const query = new URLSearchParams(parameters);
  if (version) query.set("version", version);
  const response = await fetch("/api/v1/" + endpoint + "?" + query, { signal });
  if (!response.ok) {
    const error = await response.json().catch(() => ({}));
    throw new Error(error.error || "The directory request failed.");
  }
  return response.json();
}
function showEdition(edition) {
  version = edition.id;
  const raw = edition.effective_date;
  el("edition").textContent =
    "Edition " + [raw.slice(0, 4), raw.slice(4, 6), raw.slice(6, 8)].join("–");
}
request("edition", {})
  .then(showEdition)
  .catch((error) => {
    el("edition").textContent = error.message;
  });
form.addEventListener("submit", async (event) => {
  event.preventDefault();
  const sequence = ++submitSequence;
  const mode = event.submitter?.value || "search";
  el("results").replaceChildren();
  el("status").textContent = "Checking the directory…";
  try {
    const data = await request(mode, new FormData(form));
    if (sequence !== submitSequence) return;
    showEdition(data.edition);
    const labels = {
      none: "No matching address.",
      unique: "One matching address.",
      multiple: "Multiple matching addresses.",
    };
    el("status").textContent =
      labels[data.outcome] +
      (data.truncated ? " Showing the first 20. Refine your search." : "");
    for (const row of data.addresses) {
      const li = document.createElement("li"),
        street = document.createElement("strong"),
        place = document.createElement("span");
      street.textContent = [row.street, row.house].filter(Boolean).join(" ");
      place.textContent =
        row.postcode + " " + row.locality + " · " + row.canton;
      const identity = document.createElement("small");
      identity.textContent = "Directory ID " + row.id;
      const address = document.createElement("div");
      address.append(street, identity);
      li.append(address, place);
      el("results").append(li);
    }
  } catch (error) {
    if (sequence === submitSequence) el("status").textContent = error.message;
  }
});
function suggestions(field, kind, list) {
  let timer, active;
  el(field).addEventListener("input", () => {
    clearTimeout(timer);
    active?.abort();
    el(list).replaceChildren();
    const prefix = el(field).value.trim();
    if (!prefix || (kind === "street" && !el("postcode").validity.valid))
      return;
    active = new AbortController();
    timer = setTimeout(async () => {
      const params = { kind, prefix };
      if (kind === "street") {
        params.postcode = el("postcode").value;
        params.locality = el("locality").value;
        if (!params.postcode) return;
      }
      try {
        const data = await request("autocomplete", params, active.signal);
        for (const s of data.suggestions) {
          const opt = document.createElement("option");
          opt.value = s.street || s.locality;
          opt.label = s.postcode + " " + s.locality;
          el(list).append(opt);
        }
      } catch (error) {
        if (error.name !== "AbortError")
          el("status").textContent = error.message;
      }
    }, 180);
  });
}
suggestions("locality", "locality", "places");
suggestions("street", "street", "streets");
