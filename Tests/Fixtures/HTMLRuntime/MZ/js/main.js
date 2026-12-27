// Stand-in for RPG Maker MZ's main.js.
const scriptUrls = ["js/libs/localforage.min.js", "js/rmmz_core.js", "js/rmmz_managers.js"];
class Main {
    run() {
        this.hookNwjsClose();
        this.loadMainScripts();
    }
    hookNwjsClose() {
        if (typeof nw === "object") {
            nw.Window.get().on("close", () => nw.App.quit());
        }
    }
    loadMainScripts() {
        for (const url of scriptUrls) {
            const script = document.createElement("script");
            script.type = "text/javascript";
            script.src = url;
            script.async = false;
            script.defer = true;
            script.onerror = () => fixtureErrors.push("failed to load " + url);
            document.body.appendChild(script);
        }
        window.addEventListener("load", () => SceneManager.run());
    }
}
new Main().run();
