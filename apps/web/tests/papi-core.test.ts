import { test } from "node:test";
import assert from "node:assert/strict";
import {
  clientState, limitsError, papiErrorFor, pageMeta, parseId, parsePagination, parsePortRanges, parsePowerSignal,
  pickDeployment, portInRanges, type DeployNode,
} from "../lib/papi-core.ts";

test("pagination: default 1/50, per_page dibatasi 100, nilai rusak dipakai default", () => {
  assert.deepEqual(parsePagination(new URLSearchParams()), { page: 1, perPage: 50 });
  assert.deepEqual(parsePagination(new URLSearchParams("page=3&per_page=20")), { page: 3, perPage: 20 });
  assert.deepEqual(parsePagination(new URLSearchParams("per_page=5000")), { page: 1, perPage: 100 });
  assert.deepEqual(parsePagination(new URLSearchParams("page=-2&per_page=abc")), { page: 1, perPage: 50 });
});

test("pageMeta: total_pages minimal 1 dan dihitung dari total", () => {
  assert.deepEqual(pageMeta(0, 1, 50, 0).total_pages, 1);
  assert.equal(pageMeta(101, 1, 50, 50).total_pages, 3);
  assert.equal(pageMeta(101, 2, 50, 50).current_page, 2);
  assert.equal(pageMeta(5, 1, 50, 5).count, 5);
});

test("papiErrorFor: kode bergaya Pterodactyl, konflik 409 dikirim sebagai 422", () => {
  assert.deepEqual(papiErrorFor(401), { status: 401, code: "AuthenticationException" });
  assert.deepEqual(papiErrorFor(403), { status: 403, code: "AuthorizationException" });
  assert.deepEqual(papiErrorFor(404), { status: 404, code: "NotFoundHttpException" });
  assert.deepEqual(papiErrorFor(409), { status: 422, code: "ValidationException" });
  assert.deepEqual(papiErrorFor(429), { status: 429, code: "TooManyRequestsHttpException" });
  assert.deepEqual(papiErrorFor(999), { status: 500, code: "ServerErrorException" });
});

test("parseId: hanya angka positif", () => {
  assert.equal(parseId("15"), 15);
  assert.equal(parseId("0"), null);
  assert.equal(parseId("-1"), null);
  assert.equal(parseId("1a"), null);
  assert.equal(parseId("12345678901"), null);
  assert.equal(parseId(""), null);
});

test("parsePowerSignal: signal valid, action sebagai cadangan, selain itu null", () => {
  assert.equal(parsePowerSignal({ signal: "start" }), "start");
  assert.equal(parsePowerSignal({ action: "restart" }), "restart");
  assert.equal(parsePowerSignal({ signal: "reboot" }), null);
  assert.equal(parsePowerSignal({}), null);
  assert.equal(parsePowerSignal(null), null);
  assert.equal(parsePowerSignal("start"), null);
});

test("clientState: huruf kecil", () => {
  assert.equal(clientState("RUNNING"), "running");
  assert.equal(clientState("OFFLINE"), "offline");
});

test("parsePortRanges: angka tunggal, rentang, dan tolak yang rusak", () => {
  assert.deepEqual(parsePortRanges(["25565", "30000-30010"]), [{ lo: 25565, hi: 25565 }, { lo: 30000, hi: 30010 }]);
  assert.deepEqual(parsePortRanges([]), []);
  assert.throws(() => parsePortRanges(["abc"]));
  assert.throws(() => parsePortRanges(["30010-30000"]));
  assert.throws(() => parsePortRanges(["0-10"]));
  assert.throws(() => parsePortRanges(["70000"]));
});

test("portInRanges: kosong berarti semua port diterima", () => {
  assert.equal(portInRanges(1234, []), true);
  assert.equal(portInRanges(25565, [{ lo: 25560, hi: 25570 }]), true);
  assert.equal(portInRanges(25571, [{ lo: 25560, hi: 25570 }]), false);
});

const nodes: DeployNode[] = [
  { id: "n-maint", locationExtId: 1, maintenance: true, memFree: 9999, diskFree: 9999, allocs: [{ id: "a0", port: 25565 }] },
  { id: "n-loc", locationExtId: 2, maintenance: false, memFree: 9999, diskFree: 9999, allocs: [{ id: "a1", port: 25565 }] },
  { id: "n-small", locationExtId: 1, maintenance: false, memFree: 512, diskFree: 9999, allocs: [{ id: "a2", port: 25565 }] },
  { id: "n-port", locationExtId: 1, maintenance: false, memFree: 4096, diskFree: 9999, allocs: [{ id: "a3", port: 8080 }] },
  { id: "n-ok", locationExtId: 1, maintenance: false, memFree: 4096, diskFree: 9999, allocs: [{ id: "a4", port: 25570 }] },
];

test("pickDeployment: lewati maintenance, lokasi lain, kapasitas kurang, dan port tidak cocok", () => {
  const pick = pickDeployment(nodes, { locations: [1], memoryMb: 1024, diskMb: 1000, ranges: parsePortRanges(["25560-25575"]) });
  assert.deepEqual(pick, { nodeId: "n-ok", allocationId: "a4" });
});

test("pickDeployment: null bila tidak ada yang cocok", () => {
  assert.equal(pickDeployment(nodes, { locations: [9], memoryMb: 1, diskMb: 1, ranges: [] }), null);
  assert.equal(pickDeployment(nodes, { locations: [1], memoryMb: 999999, diskMb: 1, ranges: [] }), null);
});

test("limitsError: 0 berarti tanpa batas, swap -1 tanpa batas, nilai di luar rentang ditolak", () => {
  const ok = { memory: 1024, swap: 0, disk: 5000, cpu: 100 };
  assert.equal(limitsError(ok), null);
  assert.equal(limitsError({ memory: 0, swap: 0, disk: 0, cpu: 0 }), null);
  assert.equal(limitsError({ ...ok, swap: -1 }), null);
  assert.notEqual(limitsError({ ...ok, swap: -2 }), null);
  assert.notEqual(limitsError({ ...ok, memory: 10 }), null);
  assert.notEqual(limitsError({ ...ok, memory: -1 }), null);
  assert.notEqual(limitsError({ ...ok, disk: 50 }), null);
  assert.notEqual(limitsError({ ...ok, cpu: 3 }), null);
  assert.notEqual(limitsError({ ...ok, cpu: 7000 }), null);
});
