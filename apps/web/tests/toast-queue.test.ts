// Jalankan: node --experimental-strip-types --test tests/toast-queue.test.ts
import assert from "node:assert/strict";
import { test } from "node:test";
import { MAX_VISIBLE, pushToast, type ToastItem } from "../lib/toast-queue.ts";

test("pesan yang sama dan masih tampil tidak digandakan", () => {
  let items: ToastItem[] = [];
  let id = 1;
  const a = pushToast(items, "error", "Arsip terlalu besar.", id);
  items = a.items;
  id++;
  // klik/double-click berulang menghasilkan pesan identik
  for (let i = 0; i < 3; i++) {
    const r = pushToast(items, "error", "Arsip terlalu besar.", id);
    items = r.items;
    assert.equal(r.created, false);
    assert.equal(r.id, a.id);
  }
  assert.equal(items.length, 1);
});

test("jenis sama tetapi teks beda tetap ditambahkan", () => {
  const r1 = pushToast([], "info", "A", 1);
  const r2 = pushToast(r1.items, "info", "B", 2);
  assert.equal(r2.items.length, 2);
  assert.equal(r2.created, true);
});

test("teks sama tetapi jenis beda dianggap pesan berbeda", () => {
  const r1 = pushToast([], "info", "Sama", 1);
  const r2 = pushToast(r1.items, "error", "Sama", 2);
  assert.equal(r2.items.length, 2);
});

test("maksimal MAX_VISIBLE toast tampil; yang paling lama dibuang", () => {
  let items: ToastItem[] = [];
  for (let i = 1; i <= 6; i++) items = pushToast(items, "info", `pesan ${i}`, i).items;
  assert.equal(items.length, MAX_VISIBLE);
  assert.deepEqual(items.map((t) => t.text), ["pesan 4", "pesan 5", "pesan 6"]);
});

test("setelah pesan dibuang, pesan yang sama boleh tampil lagi", () => {
  let items = pushToast([], "error", "X", 1).items;
  items = items.filter((t) => t.id !== 1); // sudah hilang otomatis
  const r = pushToast(items, "error", "X", 2);
  assert.equal(r.created, true);
});
