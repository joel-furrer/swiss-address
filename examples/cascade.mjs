// Return real options to the caller at each user selection. IDs belong to one edition.
export async function directory(base, choose, prefix) {
    async function get(route, params = {}) {
        const url = new URL(route, base.replace(/\/?$/, "/"));
        url.search = new URLSearchParams(params);
        const response = await fetch(url, { signal: AbortSignal.timeout(35000) });
        if (!response.ok) throw new Error(`Directory request failed (HTTP ${response.status})`);
        return response.json();
    }
    const version = (await get("edition")).id;
    const parents = {version};
    for (const [route, id] of [["localities", "locality_id"], ["streets", "street_id"], ["houses", "house_id"]]) {
        const page = await get(route, {...parents, prefix: route === "localities" ? prefix : ""});
        if (!page.suggestions.length) return null;
        const choice = await choose(route, page.suggestions, page.truncated);
        if (!page.suggestions.some(option => option.id === choice)) return null;
        parents[id] = choice;
    }
    return get("selection", parents);
}
