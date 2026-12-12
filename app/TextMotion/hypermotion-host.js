// Executed in the trusted player page. Generated code only runs in the player's opaque iframe.
function prepareHyperMotion(source, assets, libraries) {
    const doc = new DOMParser().parseFromString(source, "text/html");
    const compositions = [...doc.querySelectorAll("[data-composition-id]")];
    const roots = compositions.filter(element => !element.parentElement?.closest("[data-composition-id]"));
    const root = roots[0];
    if (roots.length !== 1 || !root.getAttribute("data-composition-id")?.trim()) {
        throw new Error("Expected one top-level HyperFrames composition with a data-composition-id.");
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
    const dimension = (name, fallback) => {
        const value = Math.round(Number(root.getAttribute(name)));
        return Number.isSafeInteger(value) && value > 0 ? value : fallback;
    };
    return { doc, root, width: dimension("data-width", 1920), height: dimension("data-height", 1080),
        html: "<!doctype html>" + doc.documentElement.outerHTML };
}

function inspectHyperMotionTimeline(doc, root, duration) {
    let cues = [];
    try {
        const authored = JSON.parse(doc.querySelector('script#text-motion-audio-cues[type="application/json"]')?.textContent || '[]');
        if (Array.isArray(authored)) {
            cues = authored.slice(0, 32).filter(cue => Number.isFinite(cue?.time) && cue.time >= 0 &&
                cue.time < duration && typeof cue.label === 'string')
                .map(cue => ({ time: cue.time, label: cue.label.trim().slice(0, 100) })).filter(cue => cue.label);
        }
    } catch { /* A missing or malformed audio cue sheet does not affect the animation. */ }
    if (!cues.length) {
        const seen = new Set();
        for (const child of root.children) {
            const time = Number(child.getAttribute('data-start'));
            if (!child.hasAttribute('data-start') || !Number.isFinite(time) || time <= 0 || time >= duration || seen.has(time)) continue;
            seen.add(time);
            cues.push({ time, label: (child.id || child.getAttribute('data-composition-id') || 'Scene change').slice(0, 100) });
            if (cues.length >= 12) break;
        }
        if (!cues.length) cues = [{ time: Math.min(0.08, duration * 0.1), label: 'Opening' },
            { time: duration * 0.8, label: 'Final reveal' }];
    }
    const textNodes = doc.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    const onScreenCopy = new Set();
    const timedCopy = new Map();
    const numberAttribute = (element, name) => {
        const value = element.getAttribute(name)?.trim();
        return value ? Number(value) : NaN;
    };
    for (let item = textNodes.nextNode(); item && onScreenCopy.size < 20; item = textNodes.nextNode()) {
        if (item.parentElement.closest('script, style, template, [hidden]')) continue;
        const text = item.textContent.trim().replace(/\s+/g, ' ').slice(0, 160);
        if (!text) continue;
        onScreenCopy.add(text);
        const visual = item.parentElement.closest('[data-start]');
        if (!visual || visual === root || timedCopy.size >= 20) continue;
        let start = numberAttribute(visual, 'data-start');
        for (let host = visual.parentElement.closest('[data-composition-id]'); host && host !== root;
            host = host.parentElement.closest('[data-composition-id]')) {
            start += numberAttribute(host, 'data-start');
        }
        if (!Number.isFinite(start) || start < 0 || start >= duration) continue;
        const length = numberAttribute(visual, 'data-duration');
        timedCopy.set(JSON.stringify([text, start]), {
            text, start, end: length > 0 ? Math.min(duration, start + length) : null,
        });
    }
    return { cues: cues.sort((a, b) => a.time - b.time), onScreenCopy: [...onScreenCopy],
        timedCopy: [...timedCopy.values()].sort((a, b) => a.start - b.start) };
}

async function loadHyperMotion(source, assets, libraries, validate) {
    const page = prepareHyperMotion(source, assets, libraries);
    const template = document.getElementById("hyperMotionPlayer");
    const player = document.importNode(template.content.firstElementChild, true);
    player.setAttribute("width", String(page.width));
    player.setAttribute("height", String(page.height));
    const controller = new AbortController();
    const options = { signal: controller.signal };
    let rejectPlayback;
    const playbackFailure = new Promise((_, reject) => { rejectPlayback = reject; });
    let runtimeReady;
    let phase = "starting the composition runtime";
    const runtime = new Promise(resolve => { runtimeReady = resolve; });
    const seek = (time, signal, tolerance = 0.018) => new Promise((resolve, reject) => {
        const complete = error => {
            clearTimeout(timeout);
            signal?.removeEventListener('abort', cancel);
            window.removeEventListener('message', confirm);
            if (error) reject(error);
            else resolve();
        };
        const cancel = () => complete(new Error('HyperFrames seek cancelled.'));
        const confirm = event => {
            if (event.source !== player.iframeElement?.contentWindow || event.data?.source !== "hf-preview" ||
                event.data.type !== "state" || !Number.isFinite(event.data.currentTime) ||
                Math.abs(event.data.currentTime - time) > tolerance) return;
            complete();
        };
        const timeout = setTimeout(() => complete(new Error('HyperFrames did not confirm the requested frame.')), 2000);
        window.addEventListener('message', confirm);
        signal?.addEventListener('abort', cancel, { once: true });
        player.seek(time);
    });

    window.addEventListener("message", event => {
        if (event.source !== player.iframeElement?.contentWindow) return;
        if (event.data?.source === "text-motion-hypermotion") {
            rejectPlayback(new Error(event.data.diagnostic));
        } else if (event.data?.source === "hf-preview" && event.data.type === "ready") {
            phase = "loading composition metadata";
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
        timer = setTimeout(() => reject(new Error(`The HyperFrames player timed out while ${phase}.`)), 12000);
    });
    try {
        const playback = async () => {
            const playerReady = new Promise(resolve => {
                player.addEventListener("ready", resolve, { ...options, once: true });
            });
            // The player's metadata can be ready before its iframe accepts seek commands.
            player.setAttribute("srcdoc", page.html);
            template.replaceWith(player);
            await Promise.all([playerReady, runtime]);
            phase = "seeking the timeline";
            const duration = player.duration;
            if (!Number.isFinite(duration) || duration <= 0) {
                throw new Error("The HyperFrames composition has no playable duration.");
            }
            if (validate) {
                const inset = Math.min(0.1, duration / 4);
                for (const time of [inset, duration / 2, duration - inset, 0]) {
                    await seek(time, controller.signal, 0.06);
                }
            } else {
                const playbackState = () => window.webkit?.messageHandlers?.hyperMotionPlayback?.postMessage({
                    time: player.currentTime, paused: player.paused, rate: player.playbackRate,
                    volume: player.muted ? 0 : player.volume,
                });
                for (const name of ['play', 'pause', 'ended', 'timeupdate', 'ratechange', 'volumechange']) {
                    player.addEventListener(name, playbackState);
                }
                let capture;
                window.hyperMotionCapture = {
                    async begin() {
                        const frame = player.iframeElement;
                        const canvasWidth = frame.offsetWidth;
                        const canvasHeight = frame.offsetHeight;
                        const scale = Math.min((window.innerWidth - 2) / canvasWidth,
                            (window.innerHeight - 2) / canvasHeight);
                        if (!Number.isFinite(scale) || scale <= 0 || !canvasWidth || !canvasHeight) {
                            throw new Error('The HyperMotion canvas is unavailable for export.');
                        }

                        capture = { time: player.currentTime, style: player.style.cssText, controls: player.hasAttribute('controls') };
                        player.pause();
                        player.removeAttribute('controls');
                        // The SwiftUI export controls resize the WebView. Keep the player at a
                        // fixed position and size so the iframe cannot recenter during capture.
                        Object.assign(player.style, {
                            position: 'fixed', left: '1px', top: '1px',
                            width: `${Math.floor(canvasWidth * scale)}px`,
                            height: `${Math.floor(canvasHeight * scale)}px`,
                        });
                        // The player's ResizeObserver applies the new scale after the layout pass.
                        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
                        const { x, y, width, height } = frame.getBoundingClientRect();
                        return { x, y, width, height };
                    },
                    async frame(time) {
                        await seek(time);
                    },
                    end() {
                        if (!capture) return;
                        player.style.cssText = capture.style;
                        player.seek(capture.time);
                        player.toggleAttribute('controls', capture.controls);
                        capture = undefined;
                    },
                };
            }
            return {
                duration,
                width: player.iframeElement.offsetWidth || page.width,
                height: player.iframeElement.offsetHeight || page.height,
                ...inspectHyperMotionTimeline(page.doc, page.root, duration),
            };
        };
        return await Promise.race([playback(), playbackFailure, deadline]);
    } finally {
        clearTimeout(timer);
        controller.abort();
    }
}
