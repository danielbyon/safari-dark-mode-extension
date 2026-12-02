(() => {
    const $ = (id) => document.getElementById(id);
    const main = document.querySelector("main");
    const canvas = $("series-canvas");
    const context = canvas.getContext("2d");
    const video = $("video");
    let batch = 0;

    function drawSeries(dashed, color, points) {
        context.strokeStyle = color;
        context.lineWidth = 4;
        context.setLineDash(dashed ? [6, 4] : []);
        context.beginPath();
        context.moveTo(...points[0]);
        for (const point of points.slice(1)) {
            context.lineTo(...point);
        }
        context.stroke();
    }
    drawSeries(false, "#0059a8", [[4, 45], [60, 10], [134, 18]]);
    drawSeries(true, "#a54014", [[4, 15], [60, 38], [134, 30]]);

    video.addEventListener("loadeddata", () => { video.currentTime = 0.5; }, {once: true});
    video.addEventListener("seeked", () => { video.dataset.frame = String(video.currentTime); });
    video.addEventListener("error", () => { video.dataset.frame = "error"; });

    const open = $("shadow").attachShadow({mode: "open"});
    open.innerHTML = '<style id="site-shadow-style">p { color: #473638; }</style>' +
        '<p id="open">Open shadow</p><p id="adopted">Adopted sheet</p>';
    const closed = document.createElement("div");
    closed.id = "closed-shadow";
    $("shadow").after(closed);
    closed.attachShadow({mode: "closed"}).innerHTML = '<p>Closed shadow</p>';
    const adopted = typeof CSSStyleSheet.prototype.replaceSync === "function" &&
        "adoptedStyleSheets" in open ? new CSSStyleSheet() : null;
    if (adopted) {
        adopted.replaceSync("#adopted { background-color: #e8e5fa; }");
        open.adoptedStyleSheets = [adopted];
    }

    const theme = document.createElement("link");
    theme.rel = "stylesheet";
    theme.href = "/comparison-native.css";
    theme.disabled = true;
    document.head.append(theme);
    const params = new URLSearchParams(location.search);
    if (params.get("native") === "dark") {
        theme.disabled = false;
    }
    $("site-theme").addEventListener("click", () => {
        theme.disabled = !theme.disabled;
    });

    $("form").addEventListener("submit", (event) => {
        event.preventDefault();
        $("saved").textContent = `Saved ${$("note").value} at ${$("station").value}.`;
    });

    $("site-action").addEventListener("click", async () => {
        const step = ++batch;
        let component = $("inserted");
        if (!component) {
            component = document.createElement("p");
            component.id = "inserted";
            main.append(component);
        }
        component.textContent = `Inserted component, update ${step}`;
        component.style.backgroundColor = step % 2 ? "#baf0bd" : "#fbd4b0";

        const replacement = document.createElement("link");
        replacement.rel = "stylesheet";
        replacement.href = `/comparison-alternate.css?step=${step}`;
        if (params.get("delay") === "1") {
            replacement.href += "&delay=1";
        }
        const linked = new Promise((resolve) => {
            replacement.addEventListener("load", () => resolve("loaded"), {once: true});
            replacement.addEventListener("error", () => resolve("error"), {once: true});
        });
        const prior = $("alternate");
        replacement.id = "alternate";
        prior ? prior.replaceWith(replacement) : document.head.append(replacement);

        $("dynamic").style.setProperty("--sample-color", step % 2 ? "#116191" : "#744586");
        $("inline").style.color = step % 2 ? "#075932" : "#87487c";
        $("comparison-source").sheet.cssRules[0].style.setProperty("background-color", step % 2 ? "#f5a623" : "#d5eaff");
        open.getElementById("site-shadow-style").textContent = step % 2 ? "p { color: #145e78; }" : "p { color: #753664; }";
        adopted?.replaceSync(`#adopted { background-color: ${step % 2 ? "#9edbd3" : "#f6e4ac"}; }`);
        $("series-a").setAttribute("stroke", step % 2 ? "#93351f" : "#0059a8");
        $("series-b").setAttribute("fill", step % 2 ? "#bcddfc" : "none");
        const route = new URL(location.href);
        route.searchParams.set("step", String(step));
        document.querySelector('meta[name="theme-color"]').content = step % 2 ? "#badef0" : "#fff1cf";
        history.replaceState(null, "", route);
        const sheet = await linked;
        if (step === batch) {
            $("sequence").textContent = `${step}: ${sheet}`;
        }
    });
    document.documentElement.dataset.fixtureReady = "true";
})();
