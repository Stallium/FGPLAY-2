// Stand-in for RPG Maker MZ's rmmz_core.js.
function Utils() {}
Utils.isNwjs = function() {
    return typeof require === "function" && typeof process === "object";
};
Utils.isOptionValid = function(name) {
    const args = location.search.slice(1);
    if (args.split("&").includes(name)) {
        return true;
    }
    if (this.isNwjs() && nw.App.argv.length > 0) {
        return nw.App.argv[0].split("&").includes(name);
    }
    return false;
};
function WebAudio() {}
WebAudio._context = {
    state: "running",
    suspend() { this.state = "suspended"; return Promise.resolve(); },
    resume() { this.state = "running"; return Promise.resolve(); }
};
function Input() {}
Input.clears = 0;
Input.clear = function() { this._currentState = {}; this.clears++; };
