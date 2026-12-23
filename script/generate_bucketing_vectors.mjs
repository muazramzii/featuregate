// Independent implementation of the bucketing hash described in
// docs/architecture.md. The Ruby specs compare the application against the file
// this writes, so a mistake would have to be made the same way in two languages.
//
//   node script/generate_bucketing_vectors.mjs > spec/fixtures/bucketing_vectors.json
import { createHash } from "node:crypto";

const frame = (text) => {
  const bytes = Buffer.from(text, "utf8");
  return Buffer.concat([Buffer.from(`${bytes.length}:`), bytes, Buffer.from(",")]);
};

const bucket = ({ project_id, flag_key, environment_key, salt, targeting_key }) => {
  const input = Buffer.concat([String(project_id), flag_key, environment_key, salt, targeting_key].map(frame));
  return Number(createHash("sha256").update(input).digest().readBigUInt64BE(0) % 10000n);
};

const salt = "00112233445566778899aabbccddeeff";
const cases = [
  { project_id: 1, flag_key: "new-checkout", environment_key: "production", salt, targeting_key: "demo-123" },
  { project_id: 1, flag_key: "new-checkout", environment_key: "staging", salt, targeting_key: "demo-123" },
  { project_id: 2, flag_key: "new-checkout", environment_key: "production", salt, targeting_key: "demo-123" },
  { project_id: 1, flag_key: "new-checkout", environment_key: "production", salt: "f".repeat(32), targeting_key: "demo-123" },
  { project_id: 1, flag_key: "a", environment_key: "bc", salt, targeting_key: "x" },
  { project_id: 1, flag_key: "ab", environment_key: "c", salt, targeting_key: "x" },
  { project_id: 42, flag_key: "search.v2", environment_key: "production", salt, targeting_key: "Zoë Müller" },
  { project_id: 42, flag_key: "search.v2", environment_key: "production", salt, targeting_key: "用户-7" },
  { project_id: 42, flag_key: "search.v2", environment_key: "production", salt, targeting_key: " leading and trailing " },
  { project_id: 9007199254740991, flag_key: "k", environment_key: "e", salt, targeting_key: "z".repeat(256) },
];

console.log(JSON.stringify(cases.map((input) => ({ input, bucket: bucket(input) })), null, 2));
