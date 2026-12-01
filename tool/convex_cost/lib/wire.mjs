export class WireCounter {
  constructor() {
    this.queriesAdded = new Set();
    this.queriesAnswered = new Set();
    this.answersAfterTheFirst = 0;
    this.answersToQueriesNotSeenAdded = 0;
  }

  connection() {
    let transitionChunks = [];
    return {
      sent: (data) => {
        const message = JSON.parse(data);
        if (message.type !== "ModifyQuerySet") return;
        for (const { type, queryId } of message.modifications) {
          if (type === "Add") this.queriesAdded.add(queryId);
        }
      },
      received: (data) => {
        let message = JSON.parse(data);
        if (message.type === "TransitionChunk") {
          transitionChunks.push(message.chunk);
          if (transitionChunks.length < message.totalParts) return;
          message = JSON.parse(transitionChunks.join(""));
          transitionChunks = [];
        }
        if (message.type !== "Transition") return;
        for (const { type, queryId } of message.modifications) {
          if (type !== "QueryUpdated" && type !== "QueryFailed") continue;
          if (!this.queriesAdded.has(queryId)) this.answersToQueriesNotSeenAdded++;
          if (this.queriesAnswered.has(queryId)) this.answersAfterTheFirst++;
          this.queriesAnswered.add(queryId);
        }
      },
    };
  }

  queriesAwaitingAnAnswer() {
    return [...this.queriesAdded].filter((queryId) => !this.queriesAnswered.has(queryId)).length;
  }

  misreadFor(queriesAsked) {
    const added = this.queriesAdded.size;
    const awaiting = this.queriesAwaitingAnAnswer();
    const misread =
      awaiting > 0 || this.answersToQueriesNotSeenAdded > 0 || added > queriesAsked || (queriesAsked > 0 && added === 0);
    if (!misread) return null;
    return (
      `the wire counter saw ${added} queries added for the ${queriesAsked} asked for, ${added - awaiting} of them ` +
      `answered, and ${this.answersToQueriesNotSeenAdded} answers to queries it never saw added`
    );
  }
}

export function countingSocket(counter) {
  return class extends WebSocket {
    #reader = counter.connection();

    constructor(...args) {
      super(...args);
      this.addEventListener("message", ({ data }) => this.#reader.received(data));
    }

    send(data) {
      this.#reader.sent(data);
      super.send(data);
    }
  };
}
