const assert = require("node:assert/strict");
const {createServer} = require("node:http");
const test = require("node:test");
const OpenAI = require("openai").default;
const {errorCode, publicError, streamReply} = require("../lib/openai.js");
const {makePrompt} = require("../lib/prompts.js");
const {parseRequest} = require("../lib/request.js");
const {codeIn, matches, normalizeCode} = require("../lib/access.js");
const {defaults, parseSettings} = require("../lib/settings.js");

const ask = {
  kind: "ask", question: "What about soup?", today: "Thursday", isSpoken: false, history: [],
  notes: [{number: 1, title: "Soup", body: "Onions", date: "Nov 2", mood: "good"}],
};

/** A local stand-in for the OpenAI API, so tests never need a key or the network. */
async function withOpenAI(status, events, run, code = null) {
  const seen = [];
  const server = createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => { body += chunk; });
    request.on("end", () => {
      seen.push({headers: request.headers, body: JSON.parse(body)});
      if (status !== 200) {
        response.writeHead(status, {"content-type": "application/json"});
        response.end(JSON.stringify({error: {type: "x", code, message: "secret detail"}}));
        return;
      }
      response.writeHead(200, {"content-type": "text/event-stream"});
      for (const event of events) response.write(`event: ${event.type}\ndata: ${JSON.stringify(event)}\n\n`);
      response.end();
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const client = new OpenAI({apiKey: "test", baseURL: `http://127.0.0.1:${server.address().port}`, maxRetries: 0});
  try { return await run(client, seen); } finally { server.close(); }
}

const delta = (text) => ({type: "response.output_text.delta", delta: text});
const completed = {type: "response.completed", response: {}};
const options = {model: "gpt-6-luna", effort: "low", prompt: makePrompt(parseRequest(ask))};

test("settings use Luna unless told otherwise", () => {
  assert.deepEqual(parseSettings(undefined), defaults);
  assert.equal(defaults.assistant, "openai");
  assert.equal(defaults.model, "gpt-6-luna");
  assert.deepEqual(parseSettings({model: 4, effort: "extreme", dailyLimit: -1}), defaults);
});

test("cloud answers can be turned off, and a typo counts as off", () => {
  assert.equal(parseSettings({assistant: "onDevice"}).assistant, "onDevice");
  assert.equal(parseSettings({assistant: "opnai"}).assistant, "onDevice");
});

test("bad requests are refused", () => {
  for (const data of [null, "hi", {}, {kind: "other"}, {...ask, question: " "}, {...ask, notes: Array(21).fill(ask.notes[0])}, {...ask, notes: "x"}]) {
    assert.throws(() => parseRequest(data), {code: "invalid-argument"});
  }
});

test("notes that are too long together are refused", () => {
  const notes = [1, 2].map((number) => ({...ask.notes[0], number, body: "x".repeat(300_000)}));
  assert.throws(() => parseRequest({...ask, notes}), (error) => error.details.reason === "too-long");
});

test("a reply streams in pieces, ends whole and isn't stored", () => withOpenAI(200, [delta("You wrote "), delta("about onions [1]."), completed], async (client, seen) => {
  const pieces = [];
  assert.equal(await streamReply(client, options, (piece) => pieces.push(piece)), "You wrote about onions [1].");
  assert.deepEqual(pieces, ["You wrote ", "about onions [1]."]);
  const {body} = seen[0];
  assert.equal(body.model, "gpt-6-luna");
  assert.equal(body.store, false);
  assert.deepEqual(body.reasoning, {effort: "low"});
  assert.match(body.input[0].content, /Today is Thursday[\s\S]*number="1"[\s\S]*Onions[\s\S]*What about soup/);
}));

test("a refusal is reported", () => withOpenAI(200, [{type: "response.refusal.delta", delta: "no"}], (client) =>
  assert.rejects(streamReply(client, options, () => {}), (error) => error.details.reason === "declined")));

test("a reply that stops early is an error", () => withOpenAI(200, [delta("You")], (client) =>
  assert.rejects(streamReply(client, options, () => {}), {code: "internal"})));

for (const [status, code, expected] of [[429, "rate_limit_exceeded", "unavailable"], [503, null, "unavailable"], [429, "insufficient_quota", "internal"], [401, "invalid_api_key", "internal"]]) {
  test(`error ${status} ${code} is reported without details`, () => withOpenAI(status, [], async (client) => {
    const error = await streamReply(client, options, () => {}).catch((caught) => caught);
    assert.equal(publicError(error).code, expected);
    assert.doesNotMatch(publicError(error).message + errorCode(error), /secret/);
  }, code));
}

const {createVoiceSession, makeSession, parseVoiceRequest, tools} = require("../lib/voice.js");

test("live voice is on unless turned off, and a typo counts as off", () => {
  assert.equal(parseSettings({}).voice, "openai");
  assert.equal(parseSettings({voice: "apple"}).voice, "apple");
  assert.equal(parseSettings({voice: "opnai"}).voice, "apple");
});

test("a voice session is a short-lived secret that carries the prompt and tools", async () => {
  const seen = [];
  const server = createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => { body += chunk; });
    request.on("end", () => {
      seen.push({url: request.url, body: JSON.parse(body)});
      response.writeHead(200, {"content-type": "application/json"});
      response.end(JSON.stringify({value: "ek_test", expires_at: 1, session: {}}));
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const client = new OpenAI({apiKey: "test", baseURL: `http://127.0.0.1:${server.address().port}`, maxRetries: 0});
    const session = await createVoiceSession(client, defaults, "Thursday");
    assert.deepEqual(session, {secret: "ek_test", model: defaults.voiceModel});
  } finally { server.close(); }
  assert.equal(seen[0].url, "/realtime/client_secrets");
  assert.equal(seen[0].body.expires_after.seconds, 15);
  assert.equal(seen[0].body.session.max_output_tokens, 1500);
  assert.equal(seen[0].body.session.truncation.token_limits.post_instructions, 12000);
  assert.match(seen[0].body.session.instructions, /Today is Thursday\./);
  assert.equal(seen[0].body.session.tracing, null);
  assert.equal(seen[0].body.session.tools.length, tools.length);
});

test("every tool's required fields are described", () => {
  for (const {name, parameters} of makeSession(defaults, "Thursday").tools) {
    for (const field of parameters.required) assert.ok(parameters.properties[field], `${name}.${field}`);
  }
});

test("spoken conversations are kept to a few a day", () => {
  assert.equal(defaults.dailyVoiceLimit, 15);
  assert.equal(parseSettings({dailyVoiceLimit: 3}).dailyVoiceLimit, 3);
});

test("a voice request needs a date", () => {
  assert.deepEqual(parseVoiceRequest({today: "Thursday"}), {today: "Thursday"});
  for (const data of [null, {}, {today: ""}, {today: "x".repeat(101)}]) {
    assert.throws(() => parseVoiceRequest(data), {code: "invalid-argument"});
  }
});

test("access codes are tidied, and anything that couldn't be one is refused", () => {
  assert.equal(normalizeCode("  k7qm-2xrd-9pht\n"), "K7QM-2XRD-9PHT");
  assert.equal(codeIn({kind: "tidy", code: "K7QM-2XRD-9PHT"}), "K7QM-2XRD-9PHT");
  for (const bad of [undefined, null, 7, "", "short", "has space in it", "../settings/ai", "A".repeat(41), "-STARTSWITHDASH"]) {
    assert.equal(normalizeCode(bad), undefined);
  }
  assert.equal(codeIn("K7QM-2XRD-9PHT"), undefined);
});

test("the master code opens the door, and a missing one opens nothing", () => {
  assert.equal(matches("K7QM-2XRD-9PHT-W4NB", " k7qm-2xrd-9pht-w4nb "), true);
  assert.equal(matches("K7QM-2XRD-9PHT-W4NA", "K7QM-2XRD-9PHT-W4NB"), false);
  for (const unset of [undefined, "", "short"]) assert.equal(matches("K7QM-2XRD-9PHT-W4NB", unset), false);
});
