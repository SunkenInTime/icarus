// Follows `flutter run --machine`, which mixes its own messages, each a line
// of JSON in brackets, with the text the app and the build print.

const debugAddress = /(VM Service|DevTools|Tooling Daemon).*\b(http|ws)s?:/i;

/// Hands everything that isn't a message of Flutter's to [onText], a line at
/// a time, and calls [onStop] when Flutter gives up on the app: after a failed
/// build it says so and then waits for good.
export function followFlutter(child, { onText, onStarted, onStop }) {
  const waiting = new Map();
  let appId = null;
  let lastId = 0;
  const flutter = { started: false, restart };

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
      answer("error" in sent ? { code: 1, message: String(sent.error) } : sent.result);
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
      lines.forEach(take);
    });
    stream.on("end", () => rest !== "" && take(rest));
  }

  /// Loads the edits. Answers { code, message }; code 0 is success.
  function restart() {
    if (appId === null) return Promise.resolve({ code: 1, message: "Flutter hasn't started the app yet" });
    const id = ++lastId;
    const request = { id, method: "app.restart", params: { appId, fullRestart: true, reason: "manual" } };
    return new Promise((resolve) => {
      waiting.set(id, resolve);
      child.stdin.write(`[${JSON.stringify(request)}]\n`);
    });
  }

  return flutter;
}
