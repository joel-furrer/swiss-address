// Material slides the mobile drawer off screen but leaves its links in the tab order.
(() => {
    const mobile = matchMedia("(max-width: 76.234375em)");
    const separateToc = matchMedia("(min-width: 60em)");
    const drawer = document.querySelector("#__drawer");
    const trigger = document.querySelector('.md-header label[for="__drawer"]');
    const sidebar = document.querySelector(".md-sidebar--primary");
    if (!drawer || !trigger || !sidebar) return;

    trigger.tabIndex = 0;
    trigger.setAttribute("role", "button");
    trigger.setAttribute("aria-label", "Menu");
    const controls = sidebar.querySelectorAll("a, label.md-nav__link, label.md-nav__title");
    const sections = sidebar.querySelectorAll("input.md-nav__toggle");
    function update() {
        trigger.setAttribute("aria-expanded", String(drawer.checked));
        sidebar.inert = mobile.matches && !drawer.checked;
        let panel = sidebar.querySelector(".md-nav--primary");
        for (const toggle of sections) {
            // At tablet widths Material moves the table of contents outside the drawer.
            if (toggle.id === "__toc" && separateToc.matches) toggle.checked = false;
            if (toggle.checked && panel.contains(toggle)) {
                panel = toggle.parentElement.querySelector(":scope > nav") || panel;
            }
        }
        for (const control of controls) {
            // Nested headings share the visible contents panel.
            const owner = control.closest(".md-nav--secondary") || control.closest("nav");
            control.inert = mobile.matches && owner !== panel;
            if (!control.matches("label") || control.htmlFor === "__drawer") continue;
            if (mobile.matches) {
                control.tabIndex = 0;
                control.setAttribute("role", "button");
                if (control.matches(".md-nav__title")) {
                    control.setAttribute("aria-label", "Back from " + control.textContent.trim());
                }
            } else if (control.matches(".md-nav__title")) {
                control.removeAttribute("tabindex");
                control.removeAttribute("role");
                control.removeAttribute("aria-label");
            }
        }
        return panel;
    }
    function focusPanel(panel) {
        // Avoid scrolling the drawer sideways while the panel slides into view.
        panel.querySelector("label.md-nav__title[tabindex], a").focus({ preventScroll: true });
    }
    function resize() {
        // Let Material finish moving the table of contents before transferring focus.
        requestAnimationFrame(() => {
            const panel = update();
            if (mobile.matches && drawer.checked) focusPanel(panel);
        });
    }
    mobile.addEventListener("change", resize);
    separateToc.addEventListener("change", resize);
    document.addEventListener("change", event => {
        if (event.target !== drawer && !sidebar.contains(event.target)) return;
        const panel = update();
        if (!mobile.matches) return;
        if (!drawer.checked) trigger.focus();
        else if (event.target.checked) focusPanel(panel);
        else sidebar.querySelector('label.md-nav__link[for="' + event.target.id + '"]').focus({ preventScroll: true });
    });
    document.addEventListener("keydown", event => {
        if (!mobile.matches) return;
        if (event.key === "Tab" && drawer.checked) {
            // Keep keyboard focus inside the open panel, above the dimmed page.
            const items = [...controls].filter(el => !el.inert && el.tabIndex >= 0 && el.getClientRects().length);
            const edge = event.shiftKey ? items[0] : items.at(-1);
            if (edge && event.target === edge) {
                event.preventDefault();
                (event.shiftKey ? items.at(-1) : items[0]).focus();
            }
        } else if (event.key === "Escape" && drawer.checked) {
            event.preventDefault();
            drawer.click();
        } else if (["Enter", " "].includes(event.key) &&
            (event.target === trigger || event.target.matches('.md-sidebar--primary label[role="button"]'))) {
            event.preventDefault();
            event.stopPropagation();
            event.target.click();
        }
    }, true);
    update();
})();
