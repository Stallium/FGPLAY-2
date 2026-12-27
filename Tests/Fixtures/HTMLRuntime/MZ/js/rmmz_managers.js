// Stand-in for RPG Maker MZ's rmmz_managers.js.
function DataManager() {}
DataManager.loadDatabase = function() {
    const xhr = new XMLHttpRequest();
    xhr.open("GET", "data/System.json");
    xhr.overrideMimeType("application/json");
    xhr.onload = () => { window.$dataSystem = JSON.parse(xhr.responseText); };
    xhr.send();
};
DataManager.isDatabaseLoaded = function() { return !!window.$dataSystem; };
function StorageManager() {}
StorageManager._forageKeys = [];
StorageManager._forageKeysUpdated = false;
StorageManager.isLocalMode = function() { return Utils.isNwjs(); };
StorageManager.saveZip = function(saveName, zip) {
    if (this.isLocalMode()) { return this.saveToLocalFile(saveName, zip); } else { return this.saveToForage(saveName, zip); }
};
StorageManager.loadZip = function(saveName) {
    if (this.isLocalMode()) { return this.loadFromLocalFile(saveName); } else { return this.loadFromForage(saveName); }
};
StorageManager.exists = function(saveName) {
    if (this.isLocalMode()) { return this.localFileExists(saveName); } else { return this.forageExists(saveName); }
};
StorageManager.saveToLocalFile = function(saveName, zip) {
    const fs = require("fs");
    fs.writeFileSync(this.filePath(saveName), zip);
    return Promise.resolve();
};
StorageManager.filePath = function(saveName) {
    const path = require("path");
    return path.join(path.dirname(process.mainModule.filename), "save/") + saveName + ".rmmzsave";
};
StorageManager.saveToForage = function(saveName, zip) {
    const key = this.forageKey(saveName);
    const testKey = this.forageTestKey();
    setTimeout(() => localforage.removeItem(testKey));
    return localforage
        .setItem(testKey, zip)
        .then(() => localforage.setItem(key, zip))
        .then(() => this.updateForageKeys());
};
StorageManager.loadFromForage = function(saveName) {
    return localforage.getItem(this.forageKey(saveName));
};
StorageManager.forageExists = function(saveName) {
    return !!this._forageKeys.includes(this.forageKey(saveName));
};
StorageManager.updateForageKeys = function() {
    this._forageKeys = [];
    this._forageKeysUpdated = false;
    return localforage.keys().then(keys => {
        this._forageKeys = keys;
        this._forageKeysUpdated = true;
        return 0;
    });
};
StorageManager.forageKeysUpdated = function() { return this._forageKeysUpdated; };
StorageManager.forageKey = function(saveName) {
    const gameId = $dataSystem.advanced.gameId;
    return "rmmzsave." + gameId + "." + saveName;
};
StorageManager.forageTestKey = function() {
    return "rmmzsave." + $dataSystem.advanced.gameId + ".test";
};
function SceneManager() {}
SceneManager.frameCount = 0;
SceneManager.run = function() {
    Utils.isOptionValid("test");
    DataManager.loadDatabase();
    StorageManager.updateForageKeys();
    this.requestUpdate();
};
SceneManager.requestUpdate = function() { requestAnimationFrame(this.update.bind(this)); };
SceneManager.update = function() {
    this.frameCount++;
    if (DataManager.isDatabaseLoaded() && StorageManager.forageKeysUpdated()) { window.fixtureBooted = true; }
    this.requestUpdate();
};
SceneManager.terminate = function() {
    if (Utils.isNwjs()) { nw.App.quit(); }
};
