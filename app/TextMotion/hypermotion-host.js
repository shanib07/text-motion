// Executed in the trusted player page. Generated code only runs in the player's opaque iframe.
function prepareHyperMotion(source, assets, libraries) {
    const doc = new DOMParser().parseFromString(source, "text/html");
    const compositions = [...doc.querySelectorAll("[data-composition-id]")];
    const roots = compositions.filter(element => !element.parentElement?.closest("[data-composition-id]"));
    const root = roots[0];
    const duration = Number(root?.getAttribute("data-duration"));
    if (roots.length !== 1 || !root.getAttribute("data-composition-id")?.trim() ||
        !root.hasAttribute("data-start") || Number(root.getAttribute("data-start")) !== 0 ||
        Number(root.getAttribute("data-width")) !== 1080 || Number(root.getAttribute("data-height")) !== 1920 ||
        !Number.isFinite(duration) || duration < 1 || duration > 20) {
        throw new Error("Expected one 1080 × 1920 HyperFrames root starting at 0 with a 1–20 second duration.");
    }
    if (doc.querySelector("base, link, iframe, frame, object, embed, form, meta[http-equiv], script[src], script[type=importmap], [data-composition-src], [srcset]")) {
        throw new Error("Use inline compositions, scripts and styles with the bundled libraries.");
    }
    const tags = doc.querySelectorAll("[src], image[href], image[xlink\\:href]");
    for (const tag of tags) {
        const attribute = tag.hasAttribute("src") ? "src" : tag.hasAttribute("href") ? "href" : "xlink:href";
        const path = tag.getAttribute(attribute);
        if ((tag.localName === "img" || tag.localName === "image") && Object.hasOwn(assets, path)) {
            tag.setAttribute(attribute, assets[path]);
        } else if (!/^data:image\/(?:png|jpeg|webp|gif);base64,/i.test(path)) {
            throw new Error("Use an attached image path or an inline PNG, JPEG, WebP or GIF.");
        }
    }

    const script = (content, type) => {
        const tag = doc.createElement("script");
        if (type) tag.type = type;
        tag.textContent = content.replace(/<\/script/gi, "<\\/script");
        return tag;
    };
    doc.head.prepend(
        script(`
            (() => {
                const report = message => parent.postMessage({
                    source: "text-motion-hypermotion",
                    diagnostic: String(message).slice(0, 1000)
                }, "*");
                addEventListener("error", event => {
                    const message = event.message;
                    if (message === "Script error.") {
                        report("A composition script failed. Check the inline JavaScript and timeline initialization.");
                    } else {
                        report(message || "An animation asset failed to load.");
                    }
                }, true);
                addEventListener("unhandledrejection", event => {
                    report(event.reason?.message ?? event.reason ?? "Composition initialization failed.");
                });
                addEventListener("securitypolicyviolation", () => report("The composition requested a resource outside its local assets."));
            })();
        `),
        script(JSON.stringify({ imports: libraries.imports }), "importmap"),
        script(libraries.gsap),
        script(libraries.runtime)
    );
    return { html: "<!doctype html>" + doc.documentElement.outerHTML, duration };
}

async function loadHyperMotion(source, assets, libraries, validate) {
    const page = prepareHyperMotion(source, assets, libraries);
    const player = document.querySelector("hyperframes-player");
    const controller = new AbortController();
    const options = { signal: controller.signal };
    let rejectPlayback;
    const playbackFailure = new Promise((_, reject) => { rejectPlayback = reject; });
    let runtimeReady;
    const runtime = new Promise(resolve => { runtimeReady = resolve; });
    const seek = time => new Promise(resolve => {
        const confirm = event => {
            if (event.source !== player.iframeElement?.contentWindow || event.data?.source !== "hf-preview" ||
                event.data.type !== "state" || !Number.isFinite(event.data.currentTime) ||
                Math.abs(event.data.currentTime - time) > 0.06) return;
            window.removeEventListener("message", confirm);
            resolve();
        };
        window.addEventListener("message", confirm, options);
        player.seek(time);
    });

    window.addEventListener("message", event => {
        if (event.source !== player.iframeElement?.contentWindow) return;
        if (event.data?.source === "text-motion-hypermotion") {
            rejectPlayback(new Error(event.data.diagnostic));
        } else if (event.data?.source === "hf-preview" && event.data.type === "ready") {
            runtimeReady();
        }
    }, options);
    for (const name of ["error", "playbackerror", "runtimeprotocolerror"]) {
        player.addEventListener(name, event => {
            rejectPlayback(new Error(event.detail?.message || "The HyperFrames player could not load this composition."));
        }, options);
    }

    let timer;
    const deadline = new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error("The HyperFrames player did not finish loading or seeking.")), 12000);
    });
    try {
        const playback = async () => {
            const playerReady = new Promise(resolve => {
                player.addEventListener("ready", resolve, { ...options, once: true });
            });
            // The player's metadata can be ready before its iframe accepts seek commands.
            player.setAttribute("srcdoc", page.html);
            await Promise.all([playerReady, runtime]);
            if (!Number.isFinite(player.duration) || Math.abs(player.duration - page.duration) > 0.05) {
                throw new Error("The HyperFrames timeline duration does not match the composition.");
            }
            if (validate) {
                for (const time of [0.1, page.duration / 2, page.duration - 0.1, 0]) {
                    await seek(time);
                }
            }
            return page.duration;
        };
        return await Promise.race([playback(), playbackFailure, deadline]);
    } finally {
        clearTimeout(timer);
        controller.abort();
    }
}
