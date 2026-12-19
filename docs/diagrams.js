// Render the pinned local bundle without a network request from the reader.
mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: "neutral" });

document.addEventListener("DOMContentLoaded", async () => {
    for (const [index, source] of [...document.querySelectorAll("pre.swiss-diagram")].entries()) {
        const { svg } = await mermaid.render("swiss-diagram-" + index, source.textContent);
        const viewport = document.createElement("div");
        viewport.className = "swiss-diagram";
        viewport.tabIndex = 0;
        viewport.setAttribute("role", "region");
        let heading = source.previousElementSibling;
        while (heading && !/^H[1-6]$/.test(heading.tagName)) heading = heading.previousElementSibling;
        viewport.setAttribute("aria-label", (heading?.textContent.replace(/¶$/, "") || "Architecture") + " diagram");
        viewport.style.overflowX = "auto";
        viewport.innerHTML = svg;
        const drawing = viewport.querySelector("svg");
        drawing.style.width = drawing.viewBox.baseVal.width + "px";
        drawing.style.maxWidth = "none";
        viewport.style.backgroundColor = "white";
        source.replaceWith(viewport);
    }
});
