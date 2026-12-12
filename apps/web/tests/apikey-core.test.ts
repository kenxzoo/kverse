import { test } from "node:test";
import assert from "node:assert/strict";
import {
  allows, displayPrefix, generateToken, hashToken, isWellFormed, parseBearer, validatePermissions, KEY_PREFIX,
} from "../lib/apikey-core.ts";

test("token: format kenverse_ + 32 base62, lolos validasi", () => {
  assert.equal(KEY_PREFIX, "kenverse_");
  for (let i = 0; i < 50; i++) {
    const t = generateToken();
    assert.ok(t.startsWith(KEY_PREFIX), t);
    assert.equal(t.length, KEY_PREFIX.length + 32);
    assert.ok(isWellFormed(t), t);
  }
});

test("token: rejection sampling membuang byte >= 248 (tidak bias)", () => {
  // urutan: 250 (dibuang), lalu 0 berulang; hasil harus tepat 32 karakter 'A'
  let calls = 0;
  const fake = (n: number) => {
    calls++;
    if (calls === 1) return new Uint8Array(n).fill(250); // semua dibuang
    return new Uint8Array(n).fill(0); // 'A' berulang
  };
  const t = generateToken(fake);
  assert.equal(t, KEY_PREFIX + "A".repeat(32));
  assert.equal(calls, 2);
});

test("isWellFormed menolak prefix lama, panjang, dan karakter salah", () => {
  const ok = KEY_PREFIX + "a".repeat(32);
  assert.ok(isWellFormed(ok));
  assert.ok(!isWellFormed("kxverse_1.0" + "a".repeat(32)), "format lama harus ditolak");
  assert.ok(!isWellFormed("ptlc_" + "a".repeat(32)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(33)));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31) + "-"));
  assert.ok(!isWellFormed(KEY_PREFIX + "a".repeat(31) + " "));
});

test("hashToken: SHA-256 yang diketahui", () => {
  assert.equal(hashToken("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
});

test("displayPrefix: awalan + 6 karakter, tidak membocorkan seluruh token", () => {
  const t = generateToken();
  assert.equal(displayPrefix(t).length, KEY_PREFIX.length + 6);
  assert.ok(t.startsWith(displayPrefix(t)));
});

test("parseBearer", () => {
  assert.equal(parseBearer("Bearer abc123"), "abc123");
  assert.equal(parseBearer("bearer abc123  "), "abc123");
  assert.equal(parseBearer("Basic abc"), null);
  assert.equal(parseBearer("Bearer"), null);
  assert.equal(parseBearer("Bearer a b"), null);
  assert.equal(parseBearer(null), null);
  assert.equal(parseBearer(""), null);
});

test("validatePermissions: default none untuk resource yang tidak disebut", () => {
  const r = validatePermissions("PLTA", { servers: "read" });
  assert.ok(r.ok);
  assert.deepEqual(r.perms, { servers: "read", nodes: "none", locations: "none", nests: "none", eggs: "none", users: "none" });
});

test("validatePermissions: menolak resource tak dikenal", () => {
  const r = validatePermissions("PLTC", { servers: "read", databases: "read" });
  assert.equal(r.ok, false);
});

test("validatePermissions: menolak level yang tidak tersedia untuk resource", () => {
  assert.ok(validatePermissions("PLTA", { servers: "write" }).ok); // servers PLTA: none/read/write
  assert.equal(validatePermissions("PLTA", { nodes: "write" }).ok, false); // nodes hanya none/read
  assert.equal(validatePermissions("PLTC", { servers: "write" }).ok, false); // servers PLTC hanya none/read
  assert.equal(validatePermissions("PLTC", { power: "read" }).ok, false); // power hanya none/write
  assert.ok(validatePermissions("PLTA", { users: "write" }).ok);
  assert.ok(validatePermissions("PLTC", { power: "write" }).ok);
});

test("validatePermissions: menolak level tak dikenal dan tipe input salah", () => {
  assert.equal(validatePermissions("PLTA", { servers: "admin" }).ok, false);
  assert.equal(validatePermissions("PLTA", { servers: 1 }).ok, false);
  assert.equal(validatePermissions("PLTA", null).ok, false);
  assert.equal(validatePermissions("PLTA", ["servers"]).ok, false);
});

test("validatePermissions: nama prototype tidak lolos (constructor, __proto__)", () => {
  assert.equal(validatePermissions("PLTA", { constructor: "read" }).ok, false);
  assert.equal(validatePermissions("PLTA", JSON.parse('{"__proto__":"read"}')).ok, false);
});

test("allows: write > read > none", () => {
  const p = { servers: "read", power: "write", users: "none" };
  assert.equal(allows(p, "servers", "read"), true);
  assert.equal(allows(p, "servers", "write"), false);
  assert.equal(allows(p, "power", "read"), true);
  assert.equal(allows(p, "power", "write"), true);
  assert.equal(allows(p, "users", "read"), false);
  assert.equal(allows(p, "nodes", "read"), false); // tidak ada di izin
  assert.equal(allows(null, "servers", "read"), false);
  assert.equal(allows("rusak", "servers", "read"), false);
  assert.equal(allows({}, "constructor", "read"), false); // prototype bawaan tidak dihitung izin
  assert.equal(allows({ constructor: "write" }, "constructor", "write"), true); // properti milik sendiri tetap berlaku
});
