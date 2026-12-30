// Follows `flutter run --machine`, which mixes its own messages, each a line
// of JSON in brackets, with the text the app and the build print.

/// What a load answers when Flutter took only part of the edits.
export const partly = "Flutter reported an error and loaded the rest";

const debugAddress = /(VM Service|DevTools|Tooling Daemon).*\b(http|ws)s?:/i;

/// Hands everything that isn't a message of Flutter's to [onText], a line at
/// a time, and calls [onStop] when Flutter gives up on the app: after a failed
/// build it says so and then waits for good.
export function followFlutter(child, { onText, onStarted, onStop }) {
  const waiting = new Map();
  let appId = null;
  let lastId = 0;
  let complaints = [];
  let listening = false;
  const flutter = { started: false, restart, extension, loadedPartly };

  function message(line) {
    if (!line.startsWith("[{") || !line.endsWith("}]")) return null;
    try {
      const [sent] = JSON.parse(line);
      return typeof sent.event === "string" || waiting.has(sent.id) ? sent : null;
    } catch {
      return null;
    }
  }

  function take(line) {
    const sent = message(line);
    if (sent === null) {
      // Anyone holding this address can run code in the app.
      if (!debugAddress.test(line)) onText(`${line}\n`);
      return;
    }
    if (sent.event === undefined) {
      const answer = waiting.get(sent.id);
      waiting.delete(sent.id);
      answer(sent);
    } else if (sent.event === "app.start") appId = sent.params.appId;
    else if (sent.event === "app.started") {
      flutter.started = true;
      onStarted();
    } else if (sent.event === "app.stop") {
      if (sent.params.error !== undefined) onText(`${sent.params.error}\n`);
      onStop();
    }
  }

  for (const stream of [child.stdout, child.stderr]) {
    let rest = "";
    stream.setEncoding("utf8");
    stream.on("data", (chunk) => {
      const lines = (rest + chunk).split("\n");
      rest = lines.pop();
      if (stream === child.stderr && listening) complaints.push(...lines);
      lines.forEach(take);
    });
    stream.on("end", () => rest !== "" && take(rest));
  }

  child.once("exit", () => {
    for (const answer of waiting.values()) answer({ error: "the app is gone" });
    waiting.clear();
  });

  /// Answers { result } or { error }.
  function ask(method, params) {
    if (appId === null) return Promise.resolve({ error: "Flutter hasn't started the app yet" });
    const id = ++lastId;
    return new Promise((resolve) => {
      waiting.set(id, resolve);
      child.stdin.write(`[${JSON.stringify({ id, method, params: { appId, ...params } })}]\n`);
    });
  }

  /// Loads the edits, by a [full] restart or into the app as it stands.
  /// Answers { code, message }; code 0 is success. Flutter calls it a success
  /// too when it couldn't make the translations and kept the old ones. It says
  /// so only on its error stream, where a load that went well prints nothing.
  /// The two streams don't arrive in order: what comes too late for the answer
  /// is still in [loadedPartly].
  async function restart({ full = true } = {}) {
    complaints = [];
    listening = true;
    const { result, error } = await ask("app.restart", { fullRestart: full, reason: "manual" });
    await new Promise((resolve) => setTimeout(resolve, 20));
    // What comes much later isn't about this load.
    const mine = complaints;
    setTimeout(() => complaints === mine && (listening = false), 2000);
    if (result?.code === 0 && loadedPartly()) return { code: 1, message: partly };
    return result ?? { code: 1, message: String(error) };
  }

  /// Whether the last load left something out. A warning alone doesn't say so.
  function loadedPartly() {
    const said = complaints.join("\n");
    return /error|exception/i.test(said) || (said.trim() !== "" && !/warning|deprecated/i.test(said));
  }

  /// Calls [methodName] in the app.
  function extension(methodName, params) {
    return ask("app.callServiceExtension", { methodName, params });
  }

  return flutter;
}
