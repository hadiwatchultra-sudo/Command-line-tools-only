// The dock page's `window.__TAURI_INTERNALS__`.
//
// The editor plugin's WebView loads the app's own bundle from the bridge
// server (`desktop-app/src-tauri/src/bridge/`) and injects two initialization
// scripts: a one-liner setting `window.__FLOCKBAY_BRIDGE__ = {port, token,
// chatId, debug}`, then this file. It gives the unchanged bundle the object
// Tauri would have given it, so `@tauri-apps/api` 2.8.0 and
// `@tauri-apps/plugin-dialog` 2.4.2 keep working:
//
//   * app commands and `plugin:app|*` cross the bridge socket as
//     `{"invoke":{id,cmd,args}}` and come back as `{"result":{id,ok,json|error}}`;
//     an error is handed back exactly as the command gave it (a bare string
//     for this app's commands, which callers match on);
//   * `plugin:event|listen` / `unlisten` keep the listeners here and tell the
//     bridge `subscribe` / `unsubscribe` per event name; `{"event":{name,payload}}`
//     runs each listener's callback with `{event, id, payload}`, the shape
//     `event.js` reads;
//   * `plugin:window|*` is answered here and never sent: the editor's frame
//     owns the window;
//   * `plugin:dialog|open` / `save` go to the editor plugin over the WebView's
//     own IPC (`window.ipc.postMessage`) and come back as a `message`
//     CustomEvent on `document`; message / ask / confirm use the page's own;
//   * Tauri's own drag-and-drop events (`tauri://drag-enter`, `-over`,
//     `-drop`, `-leave`) are this page's: the editor plugin posts each file
//     drag on the WebView as a `message` CustomEvent (`{"dragDrop":{type,
//     paths,position}}`), and they never cross the socket, which would hand
//     this page the app window's drags;
//   * the editor's theme (`{"hostTheme":{dark,colors,…}}`, posted whenever it
//     changes) replaces `window.__FLOCKBAY_HOST_THEME__`, which the plugin set
//     before the page ran, and is said as `flockbay:host-theme` on `window`;
//     `plugin:window|theme` answers the editor's dark or light;
//   * the editor's commands (`{"editorCommand":{name}}`: its command palette,
//     Focus Chat) are said as `flockbay:editor-command` on `window`;
//   * a `res://` path the editor asks to open (`{"openPath":{path,line?}}`:
//     the Game screen's Output) is said as `flockbay:open-path` on `window`;
//   * on the editor's Publishing Tools screen, what the app asked it to open
//     on (`{"shipAsked":{section?,item?}}`) is kept as
//     `window.__FLOCKBAY_SHIP_ASKED__`, with `at` when it arrived, and said as
//     `flockbay:ship-asked` on `window`.
//
// Plain ES2020, no imports, no build step: the plugin injects this file as is.
(function () {
  "use strict";

  const config = window.__FLOCKBAY_BRIDGE__;
  if (!config || typeof config !== "object") return;
  // WebView2 runs initialization scripts in every frame. Tauri gives its
  // internals to the top document only, and a subframe's origin would be
  // refused by the bridge (4003) on every reconnect.
  if (window.top !== window) return;
  if (config.port == null || config.port === "" || typeof config.token !== "string" || config.token === "") {
    console.error("flockbay-bridge: __FLOCKBAY_BRIDGE__ has no port or no token; __TAURI_INTERNALS__ is not defined");
    return;
  }

  const BACKOFF_FIRST_MS = 250;
  const BACKOFF_LAST_MS = 2000;
  const SERIALIZE_TO_IPC_FN = "__TAURI_TO_IPC_KEY__";
  // Events this page raises itself and never subscribes to on the app.
  const DRAG_EVENTS = {
    enter: "tauri://drag-enter",
    over: "tauri://drag-over",
    drop: "tauri://drag-drop",
    leave: "tauri://drag-leave",
  };
  const LOCAL_EVENTS = new Set(Object.values(DRAG_EVENTS));
  const socketUrl = "ws://127.0.0.1:" + config.port + "/bridge";
  // An editor screen's page (`?screen=ship`, Publishing Tools) names its
  // screen in the hello: it carries the editor's chat too, and the app counts
  // only the dock as that chat's page.
  let screen = null;
  try {
    const asked = new URLSearchParams(window.location?.search ?? "").get("screen");
    if (asked) screen = asked;
  } catch (error) {
    console.error("flockbay-bridge: the page's address was not read", error);
  }
  const helloFrame = JSON.stringify({
    hello: {
      token: config.token,
      role: "page",
      chatId: config.chatId ?? null,
      ...(screen ? { screen } : {}),
    },
  });

  let socket = null;
  // True from the hello reply until the socket closes. Before it, invokes
  // wait in `pending` unsent and subscriptions are sent by the hello reply.
  let ready = false;
  let backoff = BACKOFF_FIRST_MS;
  let lastCloseCode = null;
  let appVersion = null;
  let hostMode = null;
  let nextInvokeId = 1;
  let nextEventId = 1;
  let nextDialogId = 1;
  // invoke id -> {text, resolve, reject, sent}. Insertion order is send order.
  const pending = new Map();
  // eventId -> {event, handlerId}. Insertion order is listen order.
  const listeners = new Map();
  // event name -> live listener count.
  const listenerCounts = new Map();
  // dialog id -> resolve.
  const dialogs = new Map();

  // --- Tauri 2.8.2's callback registry.

  const callbacks = new Map();

  function transformCallback(callback, once = false) {
    const id = window.crypto.getRandomValues(new Uint32Array(1))[0];
    callbacks.set(id, (data) => {
      if (once) unregisterCallback(id);
      return callback && callback(data);
    });
    return id;
  }

  function unregisterCallback(id) {
    callbacks.delete(id);
  }

  function runCallback(id, data) {
    const callback = callbacks.get(id);
    if (callback) callback(data);
  }

  // --- The socket.

  function send(frame) {
    socket.send(typeof frame === "string" ? frame : JSON.stringify(frame));
  }

  function connect() {
    let ws;
    try {
      ws = new WebSocket(socketUrl);
    } catch (error) {
      console.error("flockbay-bridge: could not open " + socketUrl, error);
      scheduleReconnect();
      return;
    }
    socket = ws;
    ws.onopen = () => {
      if (socket === ws) ws.send(helloFrame);
    };
    ws.onmessage = (message) => {
      if (socket === ws) receive(message.data);
    };
    // A browser always follows an error with a close.
    ws.onerror = () => {};
    ws.onclose = (event) => {
      if (socket === ws) disconnected(event && event.code);
    };
  }

  function scheduleReconnect() {
    const delay = backoff;
    backoff = Math.min(backoff * 2, BACKOFF_LAST_MS);
    setTimeout(connect, delay);
  }

  function disconnected(code) {
    socket = null;
    ready = false;
    lastCloseCode = code == null ? null : code;
    // A command already sent may or may not have run, and its answer was
    // bound to the socket that just closed. One not yet sent waits for the
    // next hello. The refusal names the close code and how long the press
    // waited, as a code the failure row keeps.
    const closed = lastCloseCode == null ? "none" : String(lastCloseCode);
    for (const [id, call] of pending) {
      if (!call.sent) continue;
      pending.delete(id);
      const waited = Math.max(0, Math.round((Date.now() - call.at) / 1000));
      call.reject(`bridge_disconnected.close_${closed}.waited_${waited}s`);
    }
    scheduleReconnect();
    publishState();
  }

  function receive(data) {
    let frame;
    try {
      frame = JSON.parse(data);
    } catch {
      return;
    }
    if (!frame || typeof frame !== "object") return;
    if (frame.hello && typeof frame.hello === "object") helloReplied(frame.hello);
    else if (frame.result && typeof frame.result === "object") resultArrived(frame.result);
    else if (frame.event && typeof frame.event === "object") eventArrived(frame.event);
  }

  function helloReplied(hello) {
    if (ready) return;
    ready = true;
    backoff = BACKOFF_FIRST_MS;
    appVersion = hello.version ?? null;
    hostMode = hello.hostMode ?? null;
    // A new socket starts with no subscriptions on the app's side.
    for (const event of listenerCounts.keys()) {
      if (!LOCAL_EVENTS.has(event)) send({ subscribe: { event } });
    }
    for (const call of pending.values()) {
      if (call.sent) continue;
      call.sent = true;
      send(call.text);
    }
    publishState();
  }

  function resultArrived(result) {
    const call = pending.get(result.id);
    if (!call) return;
    pending.delete(result.id);
    publishState();
    if (result.ok !== true) {
      call.reject(result.error);
      return;
    }
    let value;
    try {
      value = JSON.parse(result.json);
    } catch (error) {
      call.reject(error);
      return;
    }
    call.resolve(value);
  }

  function eventArrived(event) {
    const name = event.name;
    // A copy: a `once` listener unlistens itself while this runs.
    for (const [eventId, listener] of Array.from(listeners)) {
      if (listener.event !== name || !listeners.has(eventId)) continue;
      try {
        runCallback(listener.handlerId, { event: name, id: eventId, payload: event.payload });
      } catch (error) {
        console.error(error);
      }
    }
  }

  // --- Commands.

  function ipcReplacer(_key, value) {
    // Tauri's IPC serializer, so an argument reaches the command the way
    // Tauri's IPC would have sent it.
    if (value instanceof Map) return Object.fromEntries(value.entries());
    if (value instanceof Uint8Array) return Array.from(value);
    if (value instanceof ArrayBuffer) return Array.from(new Uint8Array(value));
    if (value !== null && typeof value === "object" && SERIALIZE_TO_IPC_FN in value) {
      return value[SERIALIZE_TO_IPC_FN]();
    }
    return value;
  }

  function sendToApp(cmd, args) {
    const id = nextInvokeId++;
    const text = JSON.stringify({ invoke: { id, cmd, args } }, ipcReplacer);
    return new Promise((resolve, reject) => {
      const call = { text, resolve, reject, sent: false, at: Date.now() };
      pending.set(id, call);
      if (ready) {
        call.sent = true;
        send(text);
      }
      publishState();
    });
  }

  function addListener(args) {
    const eventId = nextEventId++;
    const event = String(args.event);
    listeners.set(eventId, { event, handlerId: args.handler });
    const count = (listenerCounts.get(event) || 0) + 1;
    listenerCounts.set(event, count);
    if (count === 1 && ready && !LOCAL_EVENTS.has(event)) send({ subscribe: { event } });
    publishState();
    return eventId;
  }

  // Both `__TAURI_EVENT_PLUGIN_INTERNALS__.unregisterListener` and
  // `plugin:event|unlisten` land here, in that order, for one unlisten.
  function removeListener(eventId) {
    const id = Number(eventId);
    const listener = listeners.get(id);
    if (!listener) return;
    listeners.delete(id);
    unregisterCallback(listener.handlerId);
    const left = (listenerCounts.get(listener.event) || 1) - 1;
    if (left > 0) {
      listenerCounts.set(listener.event, left);
    } else {
      listenerCounts.delete(listener.event);
      if (ready && !LOCAL_EVENTS.has(listener.event)) send({ unsubscribe: { event: listener.event } });
    }
    publishState();
  }

  function eventCommand(command, args) {
    if (command === "listen") return addListener(args);
    if (command === "unlisten") removeListener(args.eventId);
    // emit / emit_to: nothing in the bundle emits, and nothing Rust-side
    // listens for a page's events.
    return null;
  }

  function windowCommand(command) {
    switch (command) {
      case "is_visible":
        return true;
      case "is_maximized":
      case "is_minimized":
      case "is_fullscreen":
      case "is_focused":
      case "is_decorated":
      case "is_resizable":
      case "is_closable":
      case "is_maximizable":
      case "is_minimizable":
      case "is_always_on_top":
        return false;
      case "inner_size":
      case "outer_size": {
        const ratio = window.devicePixelRatio || 1;
        return {
          type: "Physical",
          width: Math.round((window.innerWidth || 0) * ratio),
          height: Math.round((window.innerHeight || 0) * ratio),
        };
      }
      case "inner_position":
      case "outer_position":
        return { type: "Physical", x: 0, y: 0 };
      case "scale_factor":
        return window.devicePixelRatio || 1;
      case "theme": {
        // The editor's dark or light, which the editor plugin hands the page.
        const host = window.__FLOCKBAY_HOST_THEME__;
        if (host && typeof host.dark === "boolean") return host.dark ? "dark" : "light";
        return typeof window.matchMedia === "function" && window.matchMedia("(prefers-color-scheme: dark)").matches
          ? "dark"
          : "light";
      }
      case "title":
        return document.title;
      default:
        // minimize, toggle_maximize, close, start_dragging, set_focus,
        // set_title, show, hide, …: the editor's frame owns the window.
        return null;
    }
  }

  function showFileDialog(kind, args) {
    const ipc = window.ipc;
    if (!ipc || typeof ipc.postMessage !== "function") return Promise.reject("bridge_dialog_ipc_missing");
    const id = nextDialogId++;
    return new Promise((resolve) => {
      dialogs.set(id, resolve);
      publishState();
      try {
        ipc.postMessage(JSON.stringify({ dialog: { id, kind, options: args.options || {} } }));
      } catch (error) {
        dialogs.delete(id);
        publishState();
        throw error;
      }
    });
  }

  // What the editor plugin posted (`post_message`): an object, or null.
  function messageDetail(event) {
    let detail = event && event.detail;
    if (typeof detail === "string") {
      try {
        detail = JSON.parse(detail);
      } catch {
        return null;
      }
    }
    return detail && typeof detail === "object" ? detail : null;
  }

  // A file drag on the WebView, raised as the event Tauri raises in the app's
  // window, with Tauri's payload: paths and position on enter and drop, the
  // position on over, nothing on leave.
  function dragArrived(event) {
    const detail = messageDetail(event);
    const drag = detail ? detail.dragDrop : null;
    if (!drag || typeof drag !== "object") return;
    const name = Object.prototype.hasOwnProperty.call(DRAG_EVENTS, drag.type) ? DRAG_EVENTS[drag.type] : null;
    if (!name) return;
    const at = drag.position && typeof drag.position === "object" ? drag.position : {};
    const position = { x: Number(at.x) || 0, y: Number(at.y) || 0 };
    const paths = Array.isArray(drag.paths) ? drag.paths.map(String) : [];
    let payload = null;
    if (drag.type === "enter" || drag.type === "drop") payload = { paths, position };
    else if (drag.type === "over") payload = { position };
    eventArrived({ name, payload });
  }

  // The editor's theme changed (or the page loaded again): kept where the
  // bundle reads it, `window.__FLOCKBAY_HOST_THEME__`, and said on `window` as
  // `flockbay:host-theme` for the page to wear it.
  function hostThemeArrived(event) {
    const detail = messageDetail(event);
    const theme = detail ? detail.hostTheme : null;
    if (!theme || typeof theme !== "object") return;
    window.__FLOCKBAY_HOST_THEME__ = theme;
    window.dispatchEvent(new CustomEvent("flockbay:host-theme", { detail: theme }));
  }

  // A command from the editor (its command palette, Focus Chat): said on
  // `window` as `flockbay:editor-command` with `{name}` (editorCommands.ts).
  function editorCommandArrived(event) {
    const detail = messageDetail(event);
    const command = detail ? detail.editorCommand : null;
    if (!command || typeof command !== "object" || typeof command.name !== "string") return;
    window.dispatchEvent(new CustomEvent("flockbay:editor-command", { detail: { name: command.name } }));
  }

  // What is selected in the editor (a node, script lines), or null: kept as
  // `window.__FLOCKBAY_EDITOR_SELECTION__` and said on `window` as
  // `flockbay:editor-selection` (editorSelection.ts).
  function editorSelectionArrived(event) {
    const detail = messageDetail(event);
    if (!detail || !Object.prototype.hasOwnProperty.call(detail, "editorSelection")) return;
    const selection = detail.editorSelection && typeof detail.editorSelection === "object" ? detail.editorSelection : null;
    window.__FLOCKBAY_EDITOR_SELECTION__ = selection;
    window.dispatchEvent(new CustomEvent("flockbay:editor-selection", { detail: selection }));
  }

  // The editor's screen in front ("Game", "Ship", "3D"...): kept as
  // `window.__FLOCKBAY_EDITOR_SCREEN__` and said on `window` as
  // `flockbay:editor-screen` (editorScreens.ts).
  function editorScreenArrived(event) {
    const detail = messageDetail(event);
    const screen = detail ? detail.editorScreen : null;
    if (typeof screen !== "string" || !screen) return;
    window.__FLOCKBAY_EDITOR_SCREEN__ = screen;
    window.dispatchEvent(new CustomEvent("flockbay:editor-screen", { detail: screen }));
  }

  // Whether the running game is older than the scene: kept as
  // `window.__FLOCKBAY_GAME_STALE__` and said on `window` as
  // `flockbay:game-stale` (editorScreens.ts).
  function gameStaleArrived(event) {
    const detail = messageDetail(event);
    if (!detail || typeof detail.gameStale !== "boolean") return;
    window.__FLOCKBAY_GAME_STALE__ = detail.gameStale;
    window.dispatchEvent(new CustomEvent("flockbay:game-stale", { detail: detail.gameStale }));
  }

  // A `res://` path the editor asks the chat to open where its own links
  // open (the Game screen's Output): said on `window` as `flockbay:open-path`
  // with `{path, line}` (editorCommands.ts).
  function openPathArrived(event) {
    const detail = messageDetail(event);
    const asked = detail ? detail.openPath : null;
    if (!asked || typeof asked !== "object" || typeof asked.path !== "string") return;
    const line = typeof asked.line === "number" && asked.line > 0 ? asked.line : null;
    window.dispatchEvent(new CustomEvent("flockbay:open-path", { detail: { path: asked.path, line } }));
  }

  // What the app asked the Publishing Tools screen to open on (a section, and
  // one thing of it): kept as `window.__FLOCKBAY_SHIP_ASKED__` for a page still
  // drawing, and said on `window` as `flockbay:ship-asked` (editorScreens.ts).
  function shipAskedArrived(event) {
    const detail = messageDetail(event);
    const asked = detail ? detail.shipAsked : null;
    if (!asked || typeof asked !== "object") return;
    const kept = {
      section: typeof asked.section === "string" && asked.section ? asked.section : null,
      item: typeof asked.item === "string" && asked.item ? asked.item : null,
      at: Date.now(),
    };
    window.__FLOCKBAY_SHIP_ASKED__ = kept;
    window.dispatchEvent(new CustomEvent("flockbay:ship-asked", { detail: kept }));
  }

  function dialogAnswered(event) {
    const detail = messageDetail(event);
    const result = detail ? detail.dialogResult : null;
    if (!result || typeof result !== "object") return;
    const id = Number(result.id);
    const resolve = dialogs.get(id);
    if (!resolve) return;
    dialogs.delete(id);
    publishState();
    resolve(result.value === undefined ? null : result.value);
  }

  function invoke(cmd, args = {}, _options) {
    const command = String(cmd);
    const payload = args == null ? {} : args;
    try {
      if (command.startsWith("plugin:event|")) {
        return Promise.resolve(eventCommand(command.slice("plugin:event|".length), payload));
      }
      if (command.startsWith("plugin:window|")) {
        return Promise.resolve(windowCommand(command.slice("plugin:window|".length)));
      }
      switch (command) {
        case "plugin:dialog|open":
          return showFileDialog("open", payload);
        case "plugin:dialog|save":
          return showFileDialog("save", payload);
        case "plugin:dialog|message":
          window.alert(String(payload.message ?? ""));
          // What plugin-dialog 2.4.2 resolves once its only button is pressed.
          return Promise.resolve("Ok");
        case "plugin:dialog|ask":
        case "plugin:dialog|confirm":
          return Promise.resolve(Boolean(window.confirm(String(payload.message ?? ""))));
        default:
          return sendToApp(command, payload);
      }
    } catch (error) {
      return Promise.reject(error);
    }
  }

  // --- Debug state, published when the bridge config asks for it.

  function publishState() {
    if (!config.debug) return;
    const counts = {};
    for (const [event, count] of listenerCounts) counts[event] = count;
    let queued = 0;
    for (const call of pending.values()) if (!call.sent) queued += 1;
    window.__FLOCKBAY_BRIDGE_STATE__ = {
      connected: ready,
      listeners: counts,
      inflight: pending.size,
      queued,
      dialogs: dialogs.size,
      lastCloseCode,
      version: appVersion,
      hostMode,
    };
  }

  window.__TAURI_INTERNALS__ = {
    callbacks,
    transformCallback,
    runCallback,
    unregisterCallback,
    metadata: {
      currentWindow: { label: "main" },
      currentWebview: { windowLabel: "main", label: "main" },
    },
    // The asset protocol is off in tauri.conf.json, so an asset URL would not
    // load. The path is returned unchanged.
    convertFileSrc: (path) => path,
    plugins: {},
    invoke,
  };
  // @tauri-apps/api 2.8.0's `_unlisten` calls this before `plugin:event|unlisten`.
  window.__TAURI_EVENT_PLUGIN_INTERNALS__ = {
    unregisterListener(_event, eventId) {
      removeListener(eventId);
    },
  };

  document.addEventListener("message", dialogAnswered);
  document.addEventListener("message", dragArrived);
  document.addEventListener("message", hostThemeArrived);
  document.addEventListener("message", editorCommandArrived);
  document.addEventListener("message", editorSelectionArrived);
  document.addEventListener("message", editorScreenArrived);
  document.addEventListener("message", gameStaleArrived);
  document.addEventListener("message", shipAskedArrived);
  document.addEventListener("message", openPathArrived);
  publishState();
  connect();
})();
