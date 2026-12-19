// Keep the bundled renderer offline. SVG paint comes from the active Material palette
// via diagrams.css, so a palette change does not replace an accessible image.
mermaid.initialize({
    startOnLoad: false,
    securityLevel: "strict",
    theme: "base",
    fontFamily: "system-ui, sans-serif",
    themeVariables: { fontSize: "16px" },
    flowchart: {
        htmlLabels: false,
        curve: "linear",
        padding: 10,
        diagramPadding: 6,
        nodeSpacing: 16,
        rankSpacing: 28,
    },
    er: { diagramPadding: 6, minEntityWidth: 85, rankSpacing: 112 },
});

document.addEventListener("DOMContentLoaded", async () => {
    for (const [index, source] of document.querySelectorAll("pre.swiss-diagram").entries()) {
        const { svg } = await mermaid.render("swiss-diagram-" + index, source.textContent);
        const template = document.createElement("template");
        template.innerHTML = svg;
        const drawing = template.content.querySelector("svg");
        // Keep the intrinsic aspect ratio and never enlarge text to fill a wide column.
        drawing.style.maxWidth = drawing.viewBox.baseVal.width + "px";
        source.replaceWith(drawing);
    }
});
