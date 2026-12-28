#!/usr/bin/env node
/*
 * check.js
 * FreeCloudKitAdmin in a browser
 *
 * The app in a browser against a server of its own, as Apps/Admin's
 * self-test has the desktop app: that the cibs load and are connected;
 * that a compiled model is deployed to a container, which is named, given
 * to someone, checked and removed; and a tenant added, refused, moved and
 * removed. Then against a server that asks who is asking, with an identity
 * provider in here (OpenID Connect, as Keycloak's): that an administrator
 * signs in and sees everything, and a customer their own containers alone.
 * The browser is a Chromium without a window, driven over its debugging
 * port with Node's own WebSocket; nothing is installed.
 *
 *   Apps/AdminWeb/build.sh
 *   node Apps/AdminWeb/check.js build/fcl-serve build/Notes.momd [build/fcltool]
 *
 * With fcltool, that the page makes the same schema of the model as it does.
 * CONSOLE names the built app's folder (default build/console). CHROME
 * names a Chrome, Chromium or chrome-headless-shell binary; without it the
 * usual places are tried. CHECK_SHOTS names a folder for screenshots. Each
 * step prints a line; the exit status says whether any failed.
 *
 * Copyright (C) 2026 FreeCloudKit contributors
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

const { spawn, spawnSync } = require("child_process");
const crypto = require("crypto");
const fs = require("fs");
const http = require("http");
const net = require("net");
const os = require("os");
const path = require("path");

const tool = process.argv[2], modelFolder = process.argv[3], fcltool = process.argv[4];
const consoleFolder = process.env.CONSOLE || path.join(__dirname, "../../build/console");
const shots = process.env.CHECK_SHOTS;
const scale = Number(process.env.CHECK_SCALE || 1);
let debugPort = Number(process.env.CHECK_DEBUG_PORT || 0);

if (!tool || !modelFolder)
{
    console.error("usage: node check.js <fcl-serve> <model.momd> [<fcltool>]");
    process.exit(2);
}

/* --- the server, and an identity provider ----------------------------- */

const freePort = () => new Promise(resolve =>
{
    const server = net.createServer().listen(0, "127.0.0.1", () =>
    {
        const port = server.address().port;

        server.close(() => resolve(port));
    });
});

async function startServer(...settings)
{
    const port = await freePort();
    const stores = fs.mkdtempSync(path.join(os.tmpdir(), "fclconsole-stores-"));
    const log = [];
    const url = "http://127.0.0.1:" + port + "/";
    const server = spawn(tool, ["-StoreURL", stores, "-Port", String(port), "-ServiceRoot", url, "-ConsoleFolder", consoleFolder, ...settings]);

    server.stdout.on("data", data => log.push(String(data)));
    server.stderr.on("data", data => log.push(String(data)));
    server.on("error", error => log.push(String(error)));

    for (let tries = 0; ; tries++)
    {
        try
        {
            if ((await fetch(url + "health")).ok)
                break;
        }
        catch (error)
        {
        }

        if (tries > 300 || server.exitCode !== null)
            throw new Error("the server did not start:\n" + log.join(""));

        await new Promise(resolve => setTimeout(resolve, 100));
    }

    return { url, log, stop: async function()
    {
        if (server.exitCode === null)
        {
            const gone = new Promise(resolve => server.on("exit", resolve));

            server.kill();
            await gone;
        }

        fs.rmSync(stores, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    } };
}

/* Signs in whoever `user` says, without asking (or declines, or ends the
   session, when told to); checks what a provider checks (the client, the
   PKCE challenge, the code's one use), and as Keycloak allows a page on
   another origin no header a form would not send. */
async function startProvider(clientID)
{
    const keys = crypto.generateKeyPairSync("rsa", { modulusLength: 2048 });
    const base64url = value => Buffer.from(value).toString("base64url");
    const codes = new Map();
    const provider = { user: "ann", grants: [], problems: [], left: [], lifetime: 300, declines: false, ended: false };
    const port = await freePort();

    provider.issuer = "http://127.0.0.1:" + port + "/realm";

    const token = user =>
    {
        const now = Math.floor(Date.now() / 1000);
        const said = base64url(JSON.stringify({ alg: "RS256", typ: "JWT", kid: "check" })) + "." +
            base64url(JSON.stringify({ iss: provider.issuer, aud: "fcl", sub: user, preferred_username: user, iat: now, exp: now + provider.lifetime, jti: crypto.randomUUID() }));

        return said + "." + crypto.sign("sha256", Buffer.from(said), keys.privateKey).toString("base64url");
    };
    const server = http.createServer(function(request, response)
    {
        const url = new URL(request.url, provider.issuer);
        const json = function(status, body)
        {
            response.writeHead(status, { "Content-Type": "application/json", "Access-Control-Allow-Origin": "*" });
            response.end(JSON.stringify(body));
        };

        if (url.pathname.endsWith("/openid-configuration"))
            json(200, { issuer: provider.issuer, authorization_endpoint: provider.issuer + "/auth", token_endpoint: provider.issuer + "/token",
                        jwks_uri: provider.issuer + "/keys", end_session_endpoint: provider.issuer + "/logout" });
        else if (url.pathname === "/realm/keys")
            json(200, { keys: [Object.assign(keys.publicKey.export({ format: "jwk" }), { kid: "check", use: "sig", alg: "RS256" })] });
        else if (url.pathname === "/realm/auth")
        {
            const asked = url.searchParams, back = new URL(asked.get("redirect_uri")), code = crypto.randomUUID();

            if (asked.get("client_id") !== clientID || asked.get("response_type") !== "code" || asked.get("code_challenge_method") !== "S256" || asked.get("scope") !== "openid profile")
                provider.problems.push("asked " + url.search);

            back.searchParams.set("state", asked.get("state"));

            if (provider.declines)
                back.searchParams.set("error", "access_denied");
            else
                back.searchParams.set("code", code);

            codes.set(code, { user: provider.user, challenge: asked.get("code_challenge"), redirect: asked.get("redirect_uri") });
            response.writeHead(302, { Location: back.href });
            response.end();
        }
        else if (url.pathname === "/realm/logout")
        {
            provider.left.push(url.searchParams.get("client_id") + " " + JSON.parse(Buffer.from(url.searchParams.get("id_token_hint").split(".")[1], "base64url")).sub);
            response.writeHead(302, { Location: url.searchParams.get("post_logout_redirect_uri") });
            response.end();
        }
        else if (url.pathname === "/realm/token")
        {
            let body = "";

            request.on("data", data => body += data);
            request.on("end", function()
            {
                const form = new URLSearchParams(body);
                let user = null;

                provider.grants.push(form.get("grant_type"));

                if (form.get("grant_type") === "authorization_code")
                {
                    const code = codes.get(form.get("code"));

                    codes.delete(form.get("code"));

                    if (code && code.redirect === form.get("redirect_uri") &&
                        crypto.createHash("sha256").update(form.get("code_verifier") || "").digest("base64url") === code.challenge)
                        user = code.user;
                }
                else if (form.get("grant_type") === "refresh_token" && !provider.ended)
                    user = (form.get("refresh_token") || "").replace(/^refresh-/, "");

                if (!user)
                    return json(400, { error: "invalid_grant", error_description: "Session not active" });

                json(200, { access_token: token(user), id_token: token(user), refresh_token: "refresh-" + user, expires_in: provider.lifetime });
            });
        }
        else
            json(404, {});
    }).listen(port, "127.0.0.1");

    provider.stop = () => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });

    return provider;
}

/* --- the browser ------------------------------------------------------ */

function findBrowser()
{
    const candidates = [process.env.CHROME,
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        "/Applications/Chromium.app/Contents/MacOS/Chromium",
        "/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome"];

    /* Playwright's, if it was ever installed for something else. */
    for (const cache of [path.join(os.homedir(), "Library/Caches/ms-playwright"), path.join(os.homedir(), ".cache/ms-playwright")])
    {
        if (!fs.existsSync(cache))
            continue;

        for (const name of fs.readdirSync(cache).filter(name => name.startsWith("chromium_headless_shell-")).sort().reverse())
            for (const folder of fs.readdirSync(path.join(cache, name)))
                candidates.push(path.join(cache, name, folder, "chrome-headless-shell"));
    }

    return candidates.find(candidate => candidate && fs.existsSync(candidate));
}

/* --- the browser ------------------------------------------------------ */

async function openPage(url)
{
    const binary = findBrowser();

    if (!binary)
        throw new Error("no Chromium found: name one with CHROME");

    const profile = fs.mkdtempSync(path.join(os.tmpdir(), "fclconsole-check-"));
    const browser = spawn(binary, ["--headless=new", "--remote-debugging-port=" + debugPort, "--user-data-dir=" + profile, "--window-size=1100,700", "--hide-scrollbars", "--no-first-run", "about:blank"], { stdio: "ignore" });
    let targets = null;

    for (let tries = 0; tries < 50 && !targets; tries++)
    {
        try
        {
            targets = await (await fetch("http://127.0.0.1:" + debugPort + "/json")).json();
        }
        catch (error)
        {
            await new Promise(resolve => setTimeout(resolve, 200));
        }
    }

    if (!targets)
    {
        browser.kill();
        throw new Error(binary + " did not open its debugging port " + debugPort);
    }

    const socket = new WebSocket(targets.find(target => target.type === "page").webSocketDebuggerUrl);

    await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });

    const waiting = new Map();
    const page = { console: [], exceptions: [], requests: [] };
    let next = 1;

    socket.onmessage = function(event)
    {
        const message = JSON.parse(event.data);

        if (message.id && waiting.has(message.id))
        {
            const { resolve, reject } = waiting.get(message.id);

            waiting.delete(message.id);
            message.error ? reject(new Error(JSON.stringify(message.error))) : resolve(message.result);
        }
        else if (message.method === "Runtime.consoleAPICalled")
            page.console.push(message.params.type + ": " + message.params.args.map(arg => arg.value !== undefined ? arg.value : arg.description).join(" "));
        else if (message.method === "Log.entryAdded")
            page.console.push(message.params.entry.level + ": " + message.params.entry.text + " " + (message.params.entry.url || ""));
        else if (message.method === "Runtime.exceptionThrown")
            page.exceptions.push(message.params.exceptionDetails.text + " " + ((message.params.exceptionDetails.exception || {}).description || ""));
        else if (message.method === "Network.requestWillBeSent")
            page.requests.push({ id: message.params.requestId, method: message.params.request.method, url: message.params.request.url });
        else if (message.method === "Network.responseReceived")
        {
            const request = page.requests.find(request => request.id === message.params.requestId);

            if (request)
                request.status = message.params.response.status;
        }
    };

    page.send = function(method, params)
    {
        const id = next++;

        socket.send(JSON.stringify({ id, method, params: params || {} }));

        return new Promise((resolve, reject) => waiting.set(id, { resolve, reject }));
    };

    page.evaluate = async function(expression)
    {
        const result = await page.send("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });

        if (result.exceptionDetails)
            throw new Error("evaluate: " + JSON.stringify(result.exceptionDetails.exception || result.exceptionDetails));

        return result.result.value;
    };

    page.sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

    page.waitFor = async function(expression, what)
    {
        const until = Date.now() + 15000;

        while (Date.now() < until)
        {
            try
            {
                if (await page.evaluate(expression))
                    return;
            }
            catch (error)
            {
            }

            await page.sleep(100);
        }

        throw new Error("timed out waiting for " + what);
    };

    page.click = async function(x, y, count)
    {
        await page.send("Input.dispatchMouseEvent", { type: "mouseMoved", x, y });

        for (let click = 1; click <= (count || 1); click++)
        {
            await page.send("Input.dispatchMouseEvent", { type: "mousePressed", x, y, button: "left", clickCount: click });
            await page.send("Input.dispatchMouseEvent", { type: "mouseReleased", x, y, button: "left", clickCount: click });
        }

        await page.sleep(150);
    };

    page.key = async function(key, code, keyCode, more)
    {
        const event = Object.assign({ key, code, windowsVirtualKeyCode: keyCode, nativeVirtualKeyCode: keyCode }, more || {});

        /* A key that types (Return) is a keyDown with its text. */
        await page.send("Input.dispatchKeyEvent", Object.assign({ type: event.text ? "keyDown" : "rawKeyDown" }, event));
        await page.send("Input.dispatchKeyEvent", Object.assign({ type: "keyUp" }, event));
        await page.sleep(100);
    };

    page.type = async function(text)
    {
        await page.send("Input.insertText", { text });
        await page.sleep(100);
    };

    page.screenshot = async function(name)
    {
        if (!shots)
            return;

        fs.mkdirSync(shots, { recursive: true });
        fs.writeFileSync(path.join(shots, name), Buffer.from((await page.send("Page.captureScreenshot", { format: "png" })).data, "base64"));
    };

    page.close = async function()
    {
        try
        {
            socket.close();
        }
        catch (error)
        {
        }

        await new Promise(function(resolve)
        {
            browser.on("exit", resolve);
            browser.kill();
        });

        fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
    };

    await page.send("Runtime.enable");
    await page.send("Log.enable");
    await page.send("Network.enable");
    await page.send("Page.enable");
    page.resize = async function(width, height)
    {
        await page.send("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor: scale, mobile: false });
        await page.sleep(300);
    };
    await page.resize(1100, 700);
    page.navigate = url => page.send("Page.navigate", { url });
    await page.navigate(url);

    return page;
}

/* --- the check -------------------------------------------------------- */

let failures = 0;

function check(what, ok, detail)
{
    if (!ok)
        failures++;

    console.log((ok ? "ok    " : "FAIL  ") + what + (detail !== undefined && detail !== "" ? "  (" + detail + ")" : ""));
}

/* The app in the page, by its controllers. */
function appIn(page)
{
    const app = { page };
    const A = "objj_msgSend(CPApp, 'delegate')";

    app.window = `${A}._window`;
    app.panel = `${A}._panel`;
    app.containers = `${app.window}._containers`;
    app.tenants = `${app.window}._tenants`;
    app.deploy = `${app.containers}._deploySheet`;
    app.move = `${app.tenants}._moveSheet`;

    app.is = expression => page.evaluate(`!!(${expression})`);
    app.text = expression => page.evaluate(`String(${expression})`);
    app.send = (receiver, selector, ...values) => `objj_msgSend(${[receiver, `'${selector}'`, ...values].join(", ")})`;
    /* Sent, and what came of it shown. */
    app.tell = (receiver, selector, ...values) => page.evaluate(`(function()
    {
        ${app.send(receiver, selector, ...values)};
        objj_msgSend(objj_msgSend(CPRunLoop, 'currentRunLoop'), 'limitDateForMode:', CPDefaultRunLoopMode);
    })()`);
    app.string = control => app.text(app.send(control, "stringValue"));
    app.status = () => app.string(`${app.window}.statusLabel`);
    app.enabled = control => app.is(app.send(control, "isEnabled"));
    app.count = list => page.evaluate(app.send(app.send(`${list}.rows`, "arrangedObjects"), "count"));
    app.chosen = (list, key) => app.text(app.send(app.send(list, "chosen"), "valueForKey:", `'${key}'`));
    app.statusBegins = words => `${app.send(`${app.window}.statusLabel`, "stringValue")}.indexOf(${JSON.stringify(words)}) === 0`;

    app.when = async function(expression, what)
    {
        try
        {
            await page.waitFor(`!!(${expression})`, what);
            check(what, true);
        }
        catch (error)
        {
            let says = "";

            try
            {
                says = await app.text(`[${app.window} && objj_msgSend(${app.window}.statusLabel, 'stringValue'), ${app.panel} && objj_msgSend(${app.panel}.statusLabel, 'stringValue'),
                    ${app.window} && ${app.deploy} && objj_msgSend(${app.deploy}.noteLabel, 'stringValue')].filter(Boolean).join(' | ')`);
            }
            catch (unread)
            {
            }

            check(what, false, "not in 15 s; the page says: " + says);
            throw new Error("it goes no further");
        }
    };

    /* A control pressed with the mouse. */
    app.press = async function(view)
    {
        const [x, y] = await page.evaluate(`(function() { var rect = (${view})._DOMElement.getBoundingClientRect(); return [rect.left + rect.width / 2, rect.top + rect.height / 2]; })()`);

        await page.click(x, y);
    };

    /* What the window shows: a button by its title. */
    app.button = title => `${allButtons(`objj_msgSend(${app.window}, 'window')`)}.find(b => objj_msgSend(b, 'title') === ${JSON.stringify(title)} && b._DOMElement.getBoundingClientRect().width)`;

    /* The field clicked into, and what is in it written over. */
    app.write = async function(field, words)
    {
        const [x, y] = await page.evaluate(`(function() { var rect = (${field})._DOMElement.getBoundingClientRect(); return [rect.left + rect.width / 2, rect.top + rect.height / 2]; })()`);

        await page.click(x, y);
        await page.key("a", "KeyA", 65, { modifiers: process.platform === "darwin" ? 4 : 2, commands: ["selectAll"] });
        await page.type(words);
    };

    /* The model given as the browser's panel gives one. */
    app.take = async function(file)
    {
        const bytes = fs.readFileSync(file).toString("base64");

        return page.evaluate(`(function()
        {
            var taken = objj_msgSend(${app.deploy}, 'takeFileNamed:bytes:', ${JSON.stringify(path.basename(file))}, Uint8Array.from(atob("${bytes}"), c => c.charCodeAt(0)));
            objj_msgSend(objj_msgSend(CPRunLoop, 'currentRunLoop'), 'limitDateForMode:', CPDefaultRunLoopMode);
            return !!taken;
        })()`);
    };

    app.answer = async function(title)
    {
        await page.waitFor(`objj_msgSend(CPApp, 'windows').some(w => w && w._isVisible && !!(${allButtons("w")}).find(b => objj_msgSend(b, 'title') === ${JSON.stringify(title)} && b._DOMElement.getBoundingClientRect().width))`, "the question");
        await page.sleep(400);
        await app.press(`objj_msgSend(CPApp, 'windows').filter(w => w && w._isVisible).reverse().map(w => (${allButtons("w")}).find(b => objj_msgSend(b, 'title') === ${JSON.stringify(title)})).find(Boolean)`);
        await page.sleep(400);
    };

    return app;
}

const allViews = window => `(function all(view) { return [view].concat(...objj_msgSend(view, 'subviews').map(all)); })(${window}._windowView)`;
const allButtons = window => `${allViews(window)}.filter(v => objj_msgSend(v, 'isKindOfClass:', CPButton))`;

/* The model's versions. */
const versions = () => fs.readdirSync(modelFolder).filter(name => name.endsWith(".mom")).sort();

/* What each cib sets, as the XIBs say. */
async function checkTheCibs(app)
{
    const page = app.page;
    const outlets = {
        [app.window]: ["tabs", "statusLabel", "saveButton", "revertButton"],
        [app.containers]: ["rows", "table", "addressLabel", "displayNameField", "ownerField", "shareURLField", "enabledButton", "addButton",
                           "removeButton", "deployButton", "exportButton", "checkButton"],
        [app.tenants]: ["rows", "table", "nameField", "displayNameField", "groupField", "enabledButton", "kindPopUp", "locationField", "schemaField", "removeButton", "moveButton", "checkButton"],
    };

    for (const owner in outlets)
        check((await app.text(`${owner}.isa.name`)) + "'s outlets are set", (await page.evaluate(`${JSON.stringify(outlets[owner])}.filter(name => !${owner}[name]).join()`)) === "");

    for (const [control, action] of [["saveButton", "save:"], ["revertButton", "revertChanges:"]])
        check(control + " sends " + action, await app.is(`objj_msgSend(${app.window}.${control}, 'action') == '${action}' && objj_msgSend(${app.window}.${control}, 'target') === ${app.window}`));

    for (const [control, action] of [["addButton", "addContainer:"], ["removeButton", "removeContainer:"], ["deployButton", "deployModel:"], ["exportButton", "exportSchema:"], ["checkButton", "checkContainer:"]])
        check(control + " sends " + action, await app.is(`objj_msgSend(${app.containers}.${control}, 'action') == '${action}' && objj_msgSend(${app.containers}.${control}, 'target') === ${app.containers}`));

    for (const [control, action] of [["removeButton", "removeTenant:"], ["moveButton", "moveTenant:"], ["checkButton", "checkTenant:"]])
        check(control + " sends " + action, await app.is(`objj_msgSend(${app.tenants}.${control}, 'action') == '${action}' && objj_msgSend(${app.tenants}.${control}, 'target') === ${app.tenants}`));

    const unanswered = await page.evaluate(`(function items(menu) { return [].concat(...objj_msgSend(menu, 'itemArray').map(item => objj_msgSend(item, 'isSeparatorItem') ? [] :
        objj_msgSend(item, 'submenu') ? items(objj_msgSend(item, 'submenu')) : [item])); })(objj_msgSend(CPApp, 'mainMenu')).filter(function(item)
        {
            var action = objj_msgSend(item, 'action');
            return !action || ![objj_msgSend(item, 'target'), ${app.window}, CPApp, new_text].some(to => to && objj_msgSend(to, 'respondsToSelector:', action));
        }).map(item => objj_msgSend(item, 'title')).join()`.replace("new_text", "objj_msgSend(objj_msgSend(CPTextField, 'alloc'), 'initWithFrame:', CGRectMakeZero())"));

    check("each menu item's command is answered", unanswered.replace(/\b(Undo|Redo),?/g, "") === "", unanswered);
}

/* What the page makes of each version of the model, and what fcltool does. */
async function checkTheSchemas(page)
{
    const sorted = value => Array.isArray(value) ? value.map(sorted) : value && typeof value === "object" ?
        Object.fromEntries(Object.keys(value).sort().map(key => [key, sorted(value[key])])) : value;

    for (const name of versions())
    {
        const file = path.join(modelFolder, name), bytes = fs.readFileSync(file).toString("base64");
        const made = await page.evaluate(`objj_msgSend(objj_msgSend(objj_msgSend(FCAModelFile, 'fileNamed:bytes:error:', 'model.mom',
            Uint8Array.from(atob("${bytes}"), c => c.charCodeAt(0)), null), 'schemaOfConfiguration:', null), 'text')`);
        const said = spawnSync(fcltool, ["schema", file], { encoding: "utf8" });

        check("the page's schema of " + name + " is fcltool's", said.status === 0 && JSON.stringify(sorted(JSON.parse(made))) === JSON.stringify(sorted(JSON.parse(said.stdout))), said.stderr);
    }
}

async function checkAContainer(app)
{
    const page = app.page, identifier = "iCloud.org.example.Notes";
    const models = versions(), older = path.join(modelFolder, models.find(name => !/ \d+\.mom$/.test(name))), newer = path.join(modelFolder, models.find(name => / \d+\.mom$/.test(name)));

    await app.press(`${app.containers}.addButton`);
    await app.when(`${app.deploy}`, "Add… shows the sheet");
    await page.sleep(500);
    check("nothing is deployed before a model is chosen", !(await app.enabled(`${app.deploy}.deployButton`)) && !(await app.enabled(`${app.deploy}.previewButton`)));
    check("a file with no model is said so", !(await app.take(__filename)), await app.string(`${app.deploy}.noteLabel`));
    await app.write(`${app.deploy}.identifierField`, identifier);
    check("the compiled model is taken", await app.take(older), await app.string(`${app.deploy}.modelLabel`));
    await app.when(app.send(`${app.deploy}.deployButton`, "isEnabled"), "the server says what it would change");
    check("which is listed, and nothing is deployed yet", (await page.evaluate(app.send(`${app.deploy}.changesTable`, "numberOfRows"))) > 1 && (await app.count(app.containers)) === 0, await app.string(`${app.deploy}.noteLabel`));
    await page.screenshot("deploy.png");
    await app.press(`${app.deploy}.deployButton`);
    await app.when(`!${app.deploy} && ${app.send(app.containers, "chosen")}`, "the model is deployed, and the sheet closes");
    check("the container is made and chosen", (await app.chosen(app.containers, "identifier")) === identifier && (await app.chosen(app.containers, "version")) === "1", await app.status());
    check("its address is shown", (await app.string(`${app.containers}.addressLabel`)).endsWith("/" + identifier + "/"), await app.string(`${app.containers}.addressLabel`));
    check("the table has it", (await page.evaluate(app.send(`${app.containers}.table`, "numberOfRows"))) === 1);

    await page.sleep(500);
    await app.write(`${app.containers}.displayNameField`, "Notes");
    await app.write(`${app.containers}.ownerField`, "ann");
    await app.press(`${app.window}.saveButton`);
    await app.when(app.statusBegins("Saved."), "it is named and given to someone");
    check("what was written is what is kept", (await app.chosen(app.containers, "displayName")) === "Notes" && (await app.chosen(app.containers, "owner")) === "ann");
    await page.screenshot("containers.png");

    await app.press(`${app.containers}.deployButton`);
    await app.when(`${app.deploy}`, "Deploy a Model… shows the sheet");
    await app.take(older);
    await app.when(`${app.send(`${app.deploy}.noteLabel`, "stringValue")}.indexOf("already") > 0`, "the same model again has nothing to deploy");
    check("and is not offered to be", !(await app.enabled(`${app.deploy}.deployButton`)) && !(await app.enabled(`${app.deploy}.identifierField`)));
    await app.take(newer);
    await app.when(app.send(`${app.deploy}.deployButton`, "isEnabled"), "the model's next version changes something");
    await page.sleep(500);
    await app.press(`${app.deploy}.deployButton`);
    await app.when(`!${app.deploy} && ${app.chosenIs(app.containers, "version", 2)}`, "and is deployed as version 2");

    await app.press(`${app.containers}.checkButton`);
    await app.when(app.statusBegins("Both its databases open"), "Check has the server open its databases");
    await page.evaluate("window.__saved = []; HTMLAnchorElement.prototype.click = function() { fetch(this.href).then(r => r.text()).then(text => window.__saved.push(this.download, text)); }; 1");
    await app.press(`${app.containers}.exportButton`);
    await app.when("window.__saved.length === 2", "Save Schema… saves what is deployed");

    const saved = await page.evaluate("window.__saved");

    check("as JSON another container takes", saved[0] === "Notes.json" && JSON.parse(saved[1]).freeCloudKitSchema === 1 && Object.keys(JSON.parse(saved[1]).entities).length > 0, saved[0]);
    await app.tell(app.window, "reload:", "null");
    await app.when(`${app.chosenIs(app.containers, "displayName", "Notes")} && ${app.chosenIs(app.containers, "owner", "ann")}`, "read again, it is as it was saved");
}

/* Cappuccino lets no one edit a field that is not wholly on the page. */
async function checkItFits(app)
{
    for (const tab of ["containers", "tenants"])
    {
        await app.tell(`${app.window}.tabs`, "selectTabViewItemAtIndex:", tab === "tenants" ? "1" : "0");

        const beyond = await app.page.evaluate(`(${allViews(`objj_msgSend(${app.window}, 'window')`)}).filter(v => ['CPTextField', 'CPButton', 'CPPopUpButton'].includes(v.isa.name.replace('$KVO_', ''))).map(v => [v, v._DOMElement.getBoundingClientRect()])
            .filter(([v, r]) => r.width && r.height && (r.left < 0 || r.top < 0 || r.right > innerWidth || r.bottom > innerHeight)).map(([v, r]) => objj_msgSend(v, 'stringValue') + ' at ' + r.right + ',' + r.bottom).join('; ')`);

        check("at " + (await app.page.evaluate("innerWidth + ' by ' + innerHeight")) + " all of the " + tab + " is on the page", !beyond, beyond);
        await app.page.screenshot("narrow-" + tab + ".png");
    }
}

async function checkRemovingIt(app)
{
    await app.press(`${app.containers}.removeButton`);
    await app.answer("Remove");
    await app.when(app.statusBegins("Removed"), "the container is removed");
    check("and gone from the list", (await app.count(app.containers)) === 0);
}

async function checkATenant(app)
{
    const page = app.page, folder = fs.mkdtempSync(path.join(os.tmpdir(), "fclconsole-tenant-"));

    await app.tell(app.window, "addTenant:", "null");
    check("New Tenant shows the tenants, and chooses one not saved yet", await app.is(`${app.send(app.send(`${app.window}.tabs`, "selectedTabViewItem"), "identifier")} === "tenants" && ${app.send(app.send(app.tenants, "chosen"), "isUnsaved")}`));
    check("the storage pop-up lists the kinds of storage", (await app.text(app.send(`${app.tenants}.kindPopUp`, "itemTitles"))) === "SQLite files,PostgreSQL,MySQL or MariaDB", await app.text(app.send(`${app.tenants}.kindPopUp`, "itemTitles")));
    await app.press(`${app.window}.revertButton`);
    await app.when(`!${app.send(`${app.window}._store`, "hasChanges")}`, "Revert takes it away");

    /* As a person adds one, and where the page is as small as the window
       and the menu bar fit in. */
    await page.resize(700, 641);
    await checkItFits(app);
    check("with no tenant chosen, there is nothing to write in", !(await app.enabled(`${app.tenants}.nameField`)) && !(await app.enabled(`${app.tenants}.groupField`)));
    await app.press(app.button("Add"));
    await page.sleep(300);
    await page.type("Not A Name");
    check("Add makes one, and what is typed is its name", (await app.string(`${app.tenants}.nameField`)) === "Not A Name", await app.string(`${app.tenants}.nameField`));
    await app.write(`${app.tenants}.groupField`, "acme-staff");
    await app.press(`${app.window}.saveButton`);
    await app.when(app.statusBegins("Not saved"), "a name no tenant can have is refused");
    console.log("      " + await app.status());
    await app.answer("OK");
    check("refused, it is still chosen and can be named again", (await app.chosen(app.tenants, "name")) === "Not A Name" && (await app.enabled(`${app.tenants}.nameField`)));
    await app.write(`${app.tenants}.nameField`, "acme");
    await app.press(`${app.window}.saveButton`);
    await app.when(app.statusBegins("Saved."), "the tenant is saved");
    check("it is in the list, saved", !(await app.is(app.send(app.send(app.tenants, "chosen"), "isUnsaved"))) && (await app.count(app.tenants)) === 1);
    check("saved, it keeps its name and can be checked and moved", !(await app.enabled(`${app.tenants}.nameField`)) && (await app.enabled(`${app.tenants}.moveButton`)) && (await app.enabled(`${app.tenants}.checkButton`)));
    await app.press(`${app.tenants}.checkButton`);
    await app.when(app.statusBegins("Both its databases open"), "Check has the server open its databases");
    check("its group is the one that was typed", (await app.chosen(app.tenants, "group")) === "acme-staff", await app.chosen(app.tenants, "group"));
    await page.screenshot("tenants.png");

    await app.press(`${app.tenants}.moveButton`);
    await app.when(app.move, "Move… shows the sheet");
    await page.sleep(500);
    await app.write(`${app.move}.locationField`, folder);
    await page.screenshot("move.png");
    await app.press(`${app.move}.moveButton`);
    await app.when(`!${app.move}`, "the server moves the tenant, and the sheet closes");
    check("the tenant is where it was moved to", (await app.chosen(app.tenants, "storeLocation")) === folder, await app.chosen(app.tenants, "storeLocation"));
    check("the window says so", (await app.status()).startsWith("Moved"), await app.status());

    await app.tell(app.send(app.tenants, "chosen"), "setEnabled:", "false");
    check("a change is there to save", await app.is(app.send(`${app.window}._store`, "hasChanges")));
    await app.press(`${app.window}.revertButton`);
    await app.when(`!${app.send(`${app.window}._store`, "hasChanges")} && ${app.chosenIs(app.tenants, "enabled", true)}`, "Revert drops it");
    await page.sleep(300);
    await app.press(`${app.tenants}.removeButton`);
    await app.answer("Remove");
    await app.when(app.statusBegins("Removed"), "the tenant is removed");
    fs.rmSync(folder, { recursive: true, force: true });
}

/* A server that asks who is asking, and lets everyone add containers. */
async function checkSigningIn()
{
    const provider = await startProvider("fcl-check");
    const server = await startServer("-JWTIssuer", provider.issuer, "-JWTAudience", "fcl", "-Administrators", "ann", "-ContainerCreators", "everyone", "-ConsoleClientID", "fcl-check");
    const page = await openPage(server.url);
    const app = appIn(page);

    app.chosenIs = chosenIs(app);

    try
    {
        const signIn = async function(user)
        {
            provider.user = user;
            await app.when(`${app.panel} && ${app.send(`${app.panel}.connectButton`, "isEnabled")} && ${app.send(`${app.panel}.statusLabel`, "stringValue")}.indexOf("Sign in at") === 0`, "the page says where to sign in");
            await page.screenshot("sign-in.png");
            await app.press(`${app.panel}.connectButton`);
            await app.when(`${app.window}`, user + " signs in at the provider, and the window opens");
        };

        const kept = `(function() { var text = sessionStorage.getItem(Object.keys(sessionStorage)[0]); return text ? JSON.parse(text) : {}; })()`;
        const signIns = `${app.window}._store._signIn`;

        provider.declines = true;
        await app.when(`${app.panel} && ${app.send(`${app.panel}.connectButton`, "isEnabled")}`, "the page asks for a sign-in");
        await app.press(`${app.panel}.connectButton`);
        await app.when(`${app.panel} && ${app.send(`${app.panel}.statusLabel`, "stringValue")} === "Signing in was declined."`, "declined at the provider, the page says so");
        check("and has no tokens", !(await page.evaluate(`${kept}.access || ${kept}.refresh`)) && !(await page.evaluate("location.search")));
        provider.declines = false;
        await page.navigate(server.url + "console/");
        await page.sleep(500);
        await signIn("ann");
        check("the code is gone from the address", !(await page.evaluate("location.search")));
        check("the provider was asked as it should be", provider.problems.length === 0 && provider.grants.join() === "authorization_code", provider.problems.join());
        check("an administrator has the containers and the tenants", await app.is(app.tenants) && await app.is(`${app.window}._manager._administrator`));
        await checkAContainer(app);
        await page.navigate(server.url + "console/");
        await page.sleep(500);
        await app.when(`${app.window}`, "loaded again, the page is still signed in");
        check("and has what was deployed", (await app.count(app.containers)) === 1);
        check("the tokens are the tab's alone", await page.evaluate(`localStorage.length === 0 && !!${kept}.access && !${kept}.verifier`));

        const first = await page.evaluate(`${kept}.access`), refreshes = () => provider.grants.filter(grant => grant === "refresh_token").length;

        await app.tell(signIns, "refresh");
        await app.when(`${kept}.access && ${kept}.access !== ${JSON.stringify(first)}`, "a fresh token is had before the one there is runs out");

        /* The store has the one it was given: run out, as here refused, it
           is to go on with the fresh one, and no one to notice. */
        const before = refreshes(), asked = page.requests.length;

        await page.evaluate(`objj_msgSend(objj_msgSend(objj_msgSend(${app.window}._store._context, 'persistentStoreCoordinator'), 'persistentStores')[0]._client, 'configuration')._providedToken = "run.out.token"; 1`);
        await app.tell(app.window, "say:", "'reading'");
        await app.tell(app.window, "reload:", "null");
        await app.when(`${app.send(`${app.window}.statusLabel`, "stringValue")} !== "reading"`, "the server is read when the store's token has run out");
        check("with the fresh one, at once", !(await app.status()) && page.requests.slice(asked).some(request => request.status === 401) && refreshes() === before, await app.status());

        provider.ended = true;
        await app.tell(signIns, "refresh");
        await app.when(app.statusBegins("You are no longer signed in"), "a session that ended at the provider is said");
        console.log("      " + await app.status());
        await app.tell(app.window, "say:", "''");
        await app.tell(signIns, "refresh");
        await app.when(app.statusBegins("You are no longer signed in"), "and again, over the sheet that says so");
        await app.answer("OK");
        provider.ended = false;

        await app.tell("objj_msgSend(CPApp, 'delegate')", "signOut:", "null");
        await page.sleep(1000);
        check("signed out at the provider too", provider.left.join() === "fcl-check ann", provider.left.join());
        check("and no token is left", !(await page.evaluate(`${kept}.access || ${kept}.refresh || ${kept}.identity`)));
        await signIn("bob");
        check("a customer has their containers alone", !(await app.is(app.tenants)) && (await page.evaluate(app.send(`${app.window}.tabs`, "numberOfTabViewItems"))) === 1);
        check("sees no one else's", (await app.count(app.containers)) === 0);

        const models = versions();

        await app.press(`${app.containers}.addButton`);
        await app.when(app.deploy, "and may add one, this server says");
        await page.sleep(500);
        await app.write(`${app.deploy}.identifierField`, "iCloud.org.example.Notes");
        await app.take(path.join(modelFolder, models[0]));
        await app.when(`${app.send(`${app.deploy}.noteLabel`, "stringValue")} && !${app.deploy}._asking`, "another's is asked for");
        check("and refused", !(await app.enabled(`${app.deploy}.deployButton`)), await app.string(`${app.deploy}.noteLabel`));
        await app.write(`${app.deploy}.identifierField`, "iCloud.com.bob.Notes");
        await app.press(`${app.deploy}.previewButton`);
        await app.when(app.send(`${app.deploy}.deployButton`, "isEnabled"), "one of their own is not");
        await app.press(`${app.deploy}.deployButton`);
        await app.when(`!${app.deploy} && ${app.send(app.containers, "chosen")}`, "it is theirs");
        check("by name, and theirs not to give away", (await app.chosen(app.containers, "owner")) === "bob" && !(await app.enabled(`${app.containers}.ownerField`)), await app.chosen(app.containers, "owner"));
        await page.screenshot("customer.png");
        check("nothing went wrong in the page", page.exceptions.length === 0, page.exceptions.join("\n"));
    }
    catch (error)
    {
        check("the signed-in check finished", false, error.message + "\n" + page.exceptions.join("\n") + "\n" + server.log.slice(-20).join(""));
        await page.screenshot("failed-signed-in.png");
    }

    await page.close();
    await server.stop();
    await provider.stop();
}

const chosenIs = app => (list, key, value) => `(${app.send(list, "chosen")} && ${app.send(app.send(list, "chosen"), "valueForKey:", `'${key}'`)} == ${JSON.stringify(value)})`;

/* A server with no sign-in, as one just installed is. */
async function checkWithNoSignIn()
{
    const server = await startServer();
    const page = await openPage(server.url);
    const app = appIn(page);

    app.chosenIs = chosenIs(app);

    try
    {
        await app.when(`${app.window}`, "the server's own address opens the app, and its window");
        check("it is the console's page", (await page.evaluate("location.pathname")) === "/console/");
        await checkTheCibs(app);

        if (fcltool)
            await checkTheSchemas(page);

        await checkAContainer(app);
        await checkRemovingIt(app);
        await checkATenant(app);
        check("nothing went wrong in the page", page.exceptions.length === 0, page.exceptions.join("\n"));
    }
    catch (error)
    {
        check("the check finished", false, error.message + "\n" + page.exceptions.join("\n") + "\n" + server.log.slice(-20).join(""));
        await page.screenshot("failed.png");
    }

    await page.close();
    await server.stop();
}

async function main()
{
    if (!debugPort)
        debugPort = await freePort();

    await checkWithNoSignIn();
    await checkSigningIn();
    console.log(failures ? failures + " failed" : "all passed");
    process.exit(failures ? 1 : 0);
}

main().catch(function(error)
{
    console.error(error);
    process.exit(1);
});
