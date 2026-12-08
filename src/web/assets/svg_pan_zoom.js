document.addEventListener("DOMContentLoaded", () => {
    const form = document.getElementById("generateTreeForm");
    const statusEl = document.getElementById("treeStatus");
    if (form && statusEl) {
        form.addEventListener("submit", () => {
            statusEl.textContent = "Calculating optimal line...";
        });
    }

    const container = document.getElementById("decisionGraph");
    const svg = container ? container.querySelector("svg") : null;
    if (!container || !svg) return;

    const parseViewBox = () => {
        const vb = svg.getAttribute("viewBox");
        if (vb) {
            const parts = vb.trim().split(/[\s,]+/).map(Number);
            if (parts.length === 4 && parts.every(Number.isFinite)) {
                return { x: parts[0], y: parts[1], w: parts[2], h: parts[3] };
            }
        }
        const w = parseFloat(svg.getAttribute("width")) || svg.getBBox().width || 800;
        const h = parseFloat(svg.getAttribute("height")) || svg.getBBox().height || 600;
        return { x: 0, y: 0, w, h };
    };

    const full = parseViewBox();
    const rect0 = container.getBoundingClientRect();
    const aspect = (rect0.width > 0 && rect0.height > 0) ? (rect0.height / rect0.width) : 1.2;

    // Frame the top of the tree at a comfortable readable scale
    const initW = Math.min(full.w, 720);
    const initH = Math.min(full.h, initW * aspect);
    const initial = {
        x: full.x + Math.max(0, (full.w - initW) / 2),
        y: full.y,
        w: initW,
        h: initH,
    };
    const view = { ...initial };

    const applyViewBox = () => {
        svg.setAttribute("viewBox", `${view.x} ${view.y} ${view.w} ${view.h}`);
    };
    svg.setAttribute("width", "100%");
    svg.setAttribute("height", "100%");
    svg.setAttribute("preserveAspectRatio", "xMidYMid meet");
    applyViewBox();

    let dragging = false;
    let startX = 0;
    let startY = 0;
    let startViewX = 0;
    let startViewY = 0;

    container.addEventListener("pointerdown", (e) => {
        if (e.button !== 0) return;
        dragging = true;
        startX = e.clientX;
        startY = e.clientY;
        startViewX = view.x;
        startViewY = view.y;
        container.classList.add("dragging");
        container.setPointerCapture(e.pointerId);
    });

    container.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        const rect = container.getBoundingClientRect();
        if (rect.width === 0 || rect.height === 0) return;
        const scale = Math.max(view.w / rect.width, view.h / rect.height);
        view.x = startViewX - (e.clientX - startX) * scale;
        view.y = startViewY - (e.clientY - startY) * scale;
        applyViewBox();
    });

    const endDrag = (e) => {
        if (!dragging) return;
        dragging = false;
        container.classList.remove("dragging");
        if (container.hasPointerCapture(e.pointerId)) {
            container.releasePointerCapture(e.pointerId);
        }
    };
    container.addEventListener("pointerup", endDrag);
    container.addEventListener("pointercancel", endDrag);

    container.addEventListener("wheel", (e) => {
        e.preventDefault();
        const rect = container.getBoundingClientRect();
        if (rect.width === 0 || rect.height === 0) return;

        const zoomFactor = e.deltaY > 0 ? 1.15 : 1 / 1.15;
        const maxW = Math.max(full.w, full.h) * 2;
        const minW = Math.min(full.w, 200) * 0.4;
        const newW = Math.min(Math.max(view.w * zoomFactor, minW), maxW);
        const newH = newW * (view.h / view.w);

        const mouseXRatio = (e.clientX - rect.left) / rect.width;
        const mouseYRatio = (e.clientY - rect.top) / rect.height;

        view.x += (view.w - newW) * mouseXRatio;
        view.y += (view.h - newH) * mouseYRatio;
        view.w = newW;
        view.h = newH;
        applyViewBox();
    }, { passive: false });

    container.addEventListener("dblclick", () => {
        Object.assign(view, initial);
        applyViewBox();
    });
});
