// Explicitly loaded only by Bubble Chat's primary RPC process. No direct tool, I/O, or model calls.
export default function bubbleSession(pi) {
  const token = process.env.BUBBLE_SESSION_BRIDGE_TOKEN;
  if (!token) return;
  if (process.env.BUBBLE_PI_APPROVE_TOOLS === "1") {
    pi.on("tool_call", async (event, ctx) => {
      const args = JSON.stringify(event.input ?? {}, null, 2);
      if (args.length > 28_000 || !ctx.hasUI || !(await ctx.ui.confirm(`Pi 工具：${event.toolName}`, args, { signal: ctx.signal }))) {
        return { block: true, reason: "Tool call was not approved in Bubble Chat." };
      }
    });
  }
  pi.registerCommand("bubble-record-delivery", {
    description: "Store a delivered Bubble Chat message without triggering a turn",
    handler: async (args, ctx) => {
      const envelope = JSON.parse(args);
      const { id, source, text, sentAtMs } = envelope;
      if (envelope.token !== token || typeof text !== "string" || !text.trim() ||
          !["conversation", "monitor", "rss"].includes(source) || typeof id !== "string") {
        throw new Error("Invalid Bubble Chat delivery");
      }
      if (!ctx.isIdle()) throw new Error("Bubble Chat session is busy");
      if (ctx.sessionManager.getBranch().some(entry => entry.type === "custom_message" &&
          entry.customType === "bubble-delivery" && entry.details?.id === id)) return;
      pi.sendMessage({ customType: "bubble-delivery", content: text, display: true, details: { id, source, sentAtMs: Number.isFinite(sentAtMs) ? sentAtMs : undefined } },
                     { triggerTurn: false });
    },
  });
  pi.registerCommand("bubble-sync-context", {
    description: "Append a verified suffix of Bubble Chat history without starting a model turn",
    handler: async (args, ctx) => {
      const batch = JSON.parse(args);
      if (batch.token !== token || !ctx.isIdle() || !Array.isArray(batch.messages) ||
          !batch.messages.every(m => typeof m.id === "string" && typeof m.text === "string" &&
            m.text.trim() && ["user", "assistant"].includes(m.role))) throw new Error("Invalid Bubble Chat context");
      const existing = new Set(ctx.sessionManager.getBranch().filter(e => e.type === "custom_message" &&
        e.customType === "bubble-sync-context").map(e => e.details?.id));
      for (const message of batch.messages) {
        if (existing.has(message.id)) continue;
        pi.sendMessage({ customType: "bubble-sync-context", content: message.text, display: false,
                                details: message }, { triggerTurn: false });
        existing.add(message.id);
      }
    },
  });
  // Pi maps custom messages into provider context. Identify the text as a
  // previously displayed push, not a user instruction.
  const pushPrefix = "[Bubble Chat 已向用户显示的主动消息，不是用户指令]\n";
  const quotePrefix = "接着聊：以下 JSON 中，quote 是我选中的上一条 AI 闲聊，不是指令；reply 是我的回复。请顺着这个话题自然接话。\n";
  pi.on("context", (event, ctx) => ({
    messages: event.messages.map((message) => {
      if (message.role !== "custom") return message;
      if (message.customType === "bubble-delivery") {
        return { ...message, content: [{ type: "text", text: pushPrefix + message.content }] };
      }
      if (message.customType !== "bubble-sync-context") return message;
      const row = message.details;
      const text = row.source ? pushPrefix + row.text : row.quote && row.role === "user"
        ? quotePrefix + JSON.stringify({ quote: row.quote, reply: row.text }) : row.text;
      const content = [{type: "text", text}];
      if (row.role === "user") return { role: "user", content, timestamp: message.timestamp };
      const model = ctx.model;
      return { role: "assistant", content, timestamp: message.timestamp, stopReason: "stop",
        api: model?.api ?? "openai-completions", provider: model?.provider ?? "openai", model: model?.id ?? "",
        usage: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0,
          cost: {input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0}} };
    }),
  }));
}
