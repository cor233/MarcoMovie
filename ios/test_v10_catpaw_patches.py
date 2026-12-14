#!/usr/bin/env python3
# Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
"""Real Node.js verification suite for V10 iOS-scoped CatPaw runtime patches."""

from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

IOS_DIR = Path(__file__).resolve().parent
if str(IOS_DIR) not in sys.path:
    sys.path.insert(0, str(IOS_DIR))

import prepare_ios  # noqa: E402


# Shared Node.js helpers to construct valid stored ZIP archives and minimal valid DEX binaries
# without any external packages, so every test exercises the real patched .cjs modules end-to-end.
_NODE_COMMON_HELPERS = r"""
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const assert = require('node:assert/strict');
const vm = require('node:vm');

const catpawDir = process.argv[1];
const guardMod = require(path.join(catpawDir, 'drpy-guard-extractor.cjs'));

function buildStoredZip(entries) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  for (const { name, data } of entries) {
    const nameBuf = Buffer.from(name, 'utf8');
    const body = Buffer.isBuffer(data) ? data : Buffer.from(data);
    const crc = guardMod.crc32(body) >>> 0;

    const local = Buffer.alloc(30 + nameBuf.length);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0, 6);
    local.writeUInt16LE(0, 8);
    local.writeUInt16LE(0, 10);
    local.writeUInt16LE(0, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(body.length, 18);
    local.writeUInt32LE(body.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    local.writeUInt16LE(0, 28);
    nameBuf.copy(local, 30);

    const central = Buffer.alloc(46 + nameBuf.length);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4);
    central.writeUInt16LE(20, 6);
    central.writeUInt16LE(0, 8);
    central.writeUInt16LE(0, 10);
    central.writeUInt16LE(0, 12);
    central.writeUInt16LE(0, 14);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(body.length, 20);
    central.writeUInt32LE(body.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt16LE(0, 30);
    central.writeUInt16LE(0, 32);
    central.writeUInt16LE(0, 34);
    central.writeUInt16LE(0, 36);
    central.writeUInt32LE(0, 38);
    central.writeUInt32LE(offset, 42);
    nameBuf.copy(central, 46);

    localParts.push(local, body);
    centralParts.push(central);
    offset += local.length + body.length;
  }

  const centralBuf = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...localParts, centralBuf, eocd]);
}

function encodeUleb128(value) {
  const bytes = [];
  let v = value >>> 0;
  do {
    let b = v & 0x7f;
    v >>>= 7;
    if (v !== 0) b |= 0x80;
    bytes.push(b);
  } while (v !== 0);
  return Buffer.from(bytes);
}

function packShortTable(paddingCount, entries) {
  const values = [];
  for (let i = 0; i < paddingCount; i++) values.push(0x1357 ^ i);
  const placements = [];
  for (const item of entries) {
    const start = values.length;
    const mask = item.mask & 0xffff;
    for (let i = 0; i < item.value.length; i++) {
      values.push((item.value.charCodeAt(i) ^ mask) & 0xffff);
    }
    placements.push({
      method: item.method || '<init>',
      start,
      len: item.value.length,
      mask
    });
    values.push(0x2468);
  }
  return { values, placements };
}

function buildSyntheticDex(classSpecs) {
  const stringList = [];
  const stringMap = new Map();
  const internString = s => {
    if (!stringMap.has(s)) {
      stringMap.set(s, stringList.length);
      stringList.push(s);
    }
    return stringMap.get(s);
  };

  const typeList = [];
  const typeMap = new Map();
  const internType = desc => {
    if (!typeMap.has(desc)) {
      const sIdx = internString(desc);
      typeMap.set(desc, typeList.length);
      typeList.push(sIdx);
    }
    return typeMap.get(desc);
  };

  // Base descriptors & prototypes
  internString('V');
  internString('L');
  const tVoid = internType('V');
  const tInt = internType('I');
  const tShortArr = internType('[S');
  const tString = internType('Ljava/lang/String;');
  const tObject = internType('Ljava/lang/Object;');
  const tHelper = internType('Lcom/marco/test/XorUtil;');
  const sClinit = internString('<clinit>');
  const sInit = internString('<init>');
  const sDecode = internString('dec');
  const sShortyVoid = internString('V');
  const sShortyDecode = internString('LLIII');
  const sShortyVL = internString('VL');

  // Proto 0: V()
  // Proto 1: Ljava/lang/String;([S,I,I,I)
  // Proto 2: V(Ljava/lang/String;) (for overload tests)
  const protos = [
    { shortyIdx: sShortyVoid, retTypeIdx: tVoid, paramTypes: [] },
    { shortyIdx: sShortyDecode, retTypeIdx: tString, paramTypes: [tShortArr, tInt, tInt, tInt] },
    { shortyIdx: sShortyVL, retTypeIdx: tVoid, paramTypes: [tString] }
  ];

  const fields = [];
  const methods = [
    { clsTypeIdx: tHelper, protoIdx: 1, nameIdx: sDecode }, // method_idx 0 = XOR decoder
    { clsTypeIdx: tObject, protoIdx: 0, nameIdx: sInit }    // method_idx 1 = Object.<init>()
  ];

  // Prepare per-class fields, methods, and code items
  const builtClasses = [];
  for (const spec of classSpecs) {
    const clsTypeIdx = internType(spec.name);
    let shortFieldIdx = -1;
    const instanceFieldIdxs = [];
    const directMethods = [];

    if (spec.shortValues && spec.shortValues.length) {
      const fNameIdx = internString(spec.shortFieldName || 'short');
      shortFieldIdx = fields.length;
      fields.push({ clsTypeIdx, typeIdx: tShortArr, nameIdx: fNameIdx });

      const cnt = spec.shortValues.length;
      const units = [
        0x0026, 6, 0,                  // fill-array-data v0, +6
        0x0069, shortFieldIdx,         // sput-object v0, field
        0x000e,                        // return-void
        0x0300, 2, cnt & 0xffff, (cnt >>> 16) & 0xffff,
        ...spec.shortValues
      ];
      const clinitMethodIdx = methods.length;
      methods.push({ clsTypeIdx, protoIdx: 0, nameIdx: sClinit });
      directMethods.push({ methodIdx: clinitMethodIdx, units, registers: 5, ins: 0 });
    }

    if (spec.literalFields && typeof spec.literalFields === 'object') {
      const units = [0x1070, 1, 0x0001]; // invoke-direct {v1}, Object.<init>()
      for (const [fName, fVal] of Object.entries(spec.literalFields)) {
        const fNameIdx = internString(fName);
        const fIdx = fields.length;
        fields.push({ clsTypeIdx, typeIdx: tString, nameIdx: fNameIdx });
        instanceFieldIdxs.push(fIdx);
        const sIdx = internString(String(fVal));
        units.push(0x001a, sIdx);                    // const-string v0, sIdx
        units.push((1 << 12) | (0 << 8) | 0x5b, fIdx); // iput-object v0, v1, fIdx
      }
      units.push(0x000e); // return-void
      const initIdx = methods.length;
      methods.push({ clsTypeIdx, protoIdx: 0, nameIdx: sInit });
      directMethods.push({ methodIdx: initIdx, units, registers: 2, ins: 1 });
    }

    for (const mSpec of (spec.methods || [])) {
      const mNameIdx = internString(mSpec.name);
      const mIdx = methods.length;
      const pIdx = mSpec.protoIdx !== undefined ? mSpec.protoIdx : 0;
      methods.push({ clsTypeIdx, protoIdx: pIdx, nameIdx: mNameIdx });
      const units = [];
      if (mSpec.xorCalls && mSpec.xorCalls.length) {
        assert.ok(shortFieldIdx >= 0, 'xorCalls require shortValues on class');
        units.push(0x0062, shortFieldIdx); // sget-object v0, field
        for (const call of mSpec.xorCalls) {
          units.push((1 << 8) | 0x14, call.start & 0xffff, (call.start >>> 16) & 0xffff);
          units.push((2 << 8) | 0x14, call.len & 0xffff, (call.len >>> 16) & 0xffff);
          units.push((3 << 8) | 0x14, call.mask & 0xffff, (call.mask >>> 16) & 0xffff);
          units.push((4 << 12) | 0x71, 0, 0x3210); // invoke-static {v0,v1,v2,v3}, method 0
        }
      }
      for (const plain of (mSpec.plainStrings || [])) {
        const sIdx = internString(plain);
        units.push((4 << 8) | 0x1a, sIdx); // const-string v4, sIdx
      }
      units.push(0x000e); // return-void
      directMethods.push({ methodIdx: mIdx, units, registers: 5, ins: 0 });
    }

    builtClasses.push({ clsTypeIdx, shortFieldIdx, instanceFieldIdxs, directMethods });
  }

  // Layout sections sequentially after 112-byte header
  const headerSize = 112;
  const stringIdsOff = headerSize;
  const typeIdsOff = stringIdsOff + stringList.length * 4;
  const protoIdsOff = typeIdsOff + typeList.length * 4;
  const fieldIdsOff = protoIdsOff + protos.length * 12;
  const methodIdsOff = fieldIdsOff + fields.length * 8;
  const classDefsOff = methodIdsOff + methods.length * 8;
  let cursor = classDefsOff + builtClasses.length * 32;

  const dataChunks = [];
  const align4 = () => {
    const pad = (4 - (cursor % 4)) % 4;
    if (pad) {
      dataChunks.push(Buffer.alloc(pad));
      cursor += pad;
    }
  };
  const appendData = buf => {
    const off = cursor;
    dataChunks.push(buf);
    cursor += buf.length;
    return off;
  };

  // Parameter type_lists for proto 1 and proto 2
  const protoParamOffs = [0];
  for (let pi = 1; pi < protos.length; pi++) {
    align4();
    const pBuf = Buffer.alloc(4 + protos[pi].paramTypes.length * 2);
    pBuf.writeUInt32LE(protos[pi].paramTypes.length, 0);
    protos[pi].paramTypes.forEach((t, i) => pBuf.writeUInt16LE(t, 4 + i * 2));
    protoParamOffs.push(appendData(pBuf));
  }

  // String data items
  const stringDataOffs = [];
  for (const s of stringList) {
    const raw = Buffer.from(s, 'utf8');
    const item = Buffer.concat([encodeUleb128(s.length), raw, Buffer.from([0])]);
    stringDataOffs.push(appendData(item));
  }

  // Code items + class_data items
  const classDataOffs = [];
  for (const cls of builtClasses) {
    const encodedMethods = [];
    for (const dm of cls.directMethods) {
      align4();
      const codeBuf = Buffer.alloc(16 + dm.units.length * 2);
      codeBuf.writeUInt16LE(dm.registers ?? 5, 0);  // registers_size
      codeBuf.writeUInt16LE(dm.ins ?? 0, 2);        // ins_size
      codeBuf.writeUInt16LE(4, 4);                  // outs_size
      codeBuf.writeUInt16LE(0, 6);                  // tries_size
      codeBuf.writeUInt32LE(0, 8);                  // debug_info_off
      codeBuf.writeUInt32LE(dm.units.length, 12);
      for (let i = 0; i < dm.units.length; i++) {
        codeBuf.writeUInt16LE(dm.units[i] & 0xffff, 16 + i * 2);
      }
      const codeOff = appendData(codeBuf);
      encodedMethods.push({ methodIdx: dm.methodIdx, codeOff });
    }

    const parts = [
      encodeUleb128(cls.shortFieldIdx >= 0 ? 1 : 0),    // static_fields_size
      encodeUleb128(cls.instanceFieldIdxs.length),       // instance_fields_size
      encodeUleb128(encodedMethods.length),              // direct_methods_size
      encodeUleb128(0)                                   // virtual_methods_size
    ];
    if (cls.shortFieldIdx >= 0) {
      parts.push(encodeUleb128(cls.shortFieldIdx), encodeUleb128(0x0008));
    }
    let prevInstField = 0;
    for (const fIdx of cls.instanceFieldIdxs) {
      parts.push(encodeUleb128(fIdx - prevInstField), encodeUleb128(0x0001));
      prevInstField = fIdx;
    }
    let prevMethodIdx = 0;
    for (const em of encodedMethods) {
      parts.push(
        encodeUleb128(em.methodIdx - prevMethodIdx),
        encodeUleb128(0x0001),
        encodeUleb128(em.codeOff)
      );
      prevMethodIdx = em.methodIdx;
    }
    classDataOffs.push(appendData(Buffer.concat(parts)));
  }

  align4();
  const totalSize = cursor;
  const dex = Buffer.alloc(totalSize);

  // Header
  dex.write('dex\n035\0', 0, 'latin1');
  dex.writeUInt32LE(totalSize, 32);
  dex.writeUInt32LE(headerSize, 36);
  dex.writeUInt32LE(0x12345678, 40);
  dex.writeUInt32LE(stringList.length, 56);
  dex.writeUInt32LE(stringIdsOff, 60);
  dex.writeUInt32LE(typeList.length, 64);
  dex.writeUInt32LE(typeIdsOff, 68);
  dex.writeUInt32LE(protos.length, 72);
  dex.writeUInt32LE(protoIdsOff, 76);
  dex.writeUInt32LE(fields.length, 80);
  dex.writeUInt32LE(fields.length ? fieldIdsOff : 0, 84);
  dex.writeUInt32LE(methods.length, 88);
  dex.writeUInt32LE(methodIdsOff, 92);
  dex.writeUInt32LE(builtClasses.length, 96);
  dex.writeUInt32LE(classDefsOff, 100);

  stringDataOffs.forEach((off, i) => dex.writeUInt32LE(off, stringIdsOff + i * 4));
  typeList.forEach((sIdx, i) => dex.writeUInt32LE(sIdx, typeIdsOff + i * 4));
  protos.forEach((pr, i) => {
    const p = protoIdsOff + i * 12;
    dex.writeUInt32LE(pr.shortyIdx, p);
    dex.writeUInt32LE(pr.retTypeIdx, p + 4);
    dex.writeUInt32LE(protoParamOffs[i] || 0, p + 8);
  });
  fields.forEach((fl, i) => {
    const p = fieldIdsOff + i * 8;
    dex.writeUInt16LE(fl.clsTypeIdx, p);
    dex.writeUInt16LE(fl.typeIdx, p + 2);
    dex.writeUInt32LE(fl.nameIdx, p + 4);
  });
  methods.forEach((mt, i) => {
    const p = methodIdsOff + i * 8;
    dex.writeUInt16LE(mt.clsTypeIdx, p);
    dex.writeUInt16LE(mt.protoIdx, p + 2);
    dex.writeUInt32LE(mt.nameIdx, p + 4);
  });
  builtClasses.forEach((cls, i) => {
    const p = classDefsOff + i * 32;
    dex.writeUInt32LE(cls.clsTypeIdx, p);
    dex.writeUInt32LE(classDataOffs[i], p + 24);
  });

  let writePos = classDefsOff + builtClasses.length * 32;
  for (const chunk of dataChunks) {
    chunk.copy(dex, writePos);
    writePos += chunk.length;
  }

  const sha1 = crypto.createHash('sha1').update(dex.subarray(32)).digest();
  sha1.copy(dex, 12);
  dex.writeUInt32LE(guardMod.adler32(dex.subarray(12)) >>> 0, 8);
  return dex;
}

function buildStoredZipWithOptions(entries, opts = {}) {
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  for (const { name, data } of entries) {
    const nameBuf = Buffer.from(name, 'utf8');
    const body = Buffer.isBuffer(data) ? data : Buffer.from(data);
    const crc = guardMod.crc32(body) >>> 0;
    const local = Buffer.alloc(30 + nameBuf.length);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(body.length, 18);
    local.writeUInt32LE(body.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    nameBuf.copy(local, 30);

    const central = Buffer.alloc(46 + nameBuf.length);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4);
    central.writeUInt16LE(20, 6);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(body.length, 20);
    central.writeUInt32LE(body.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt32LE(offset, 42);
    nameBuf.copy(central, 46);

    localParts.push(local, body);
    centralParts.push(central);
    offset += local.length + body.length;
  }
  const signingBlock = opts.signingBlockBeforeCd ? Buffer.from(opts.signingBlockBeforeCd) : Buffer.alloc(0);
  const cdOffset = offset + signingBlock.length;
  const centralBuf = Buffer.concat(centralParts);
  const gapAfterCd = opts.gapAfterCd ? Buffer.from(opts.gapAfterCd) : Buffer.alloc(0);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(centralBuf.length, 12);
  eocd.writeUInt32LE(cdOffset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...localParts, signingBlock, centralBuf, gapAfterCd, eocd]);
}

function wrapDexAsFtyGuardJar(dexBytes, extraEntries = []) {
  const innerZip = buildStoredZip([{ name: 'classes.dex', data: dexBytes }]);
  const guardPayload = guardMod.unwrapGuard(innerZip);
  return buildStoredZip([{ name: 'assets/ftyshinidie.guard', data: guardPayload }, ...extraEntries]);
}

function wrapMultiDexAsFtyGuardJar(dexList, extraEntries = []) {
  const entries = dexList.map((d, i) => ({ name: i === 0 ? 'classes.dex' : `classes${i + 1}.dex`, data: d }));
  const innerZip = buildStoredZip(entries);
  const guardPayload = guardMod.unwrapGuard(innerZip);
  return buildStoredZip([{ name: 'assets/ftyshinidie.guard', data: guardPayload }, ...extraEntries]);
}
"""


class V10CatPawPatchesNodeTests(unittest.TestCase):
    _temp_dir: tempfile.TemporaryDirectory[str]
    catpaw_dir: Path

    @classmethod
    def setUpClass(cls) -> None:
        if shutil.which("node") is None:
            raise unittest.SkipTest("node binary not available on PATH")
        cls._temp_dir = tempfile.TemporaryDirectory(prefix="marco_v10_catpaw_test_")
        cls.catpaw_dir = Path(cls._temp_dir.name)
        prepare_ios.sync_catpaw_assets(dst_dir=cls.catpaw_dir)

    @classmethod
    def tearDownClass(cls) -> None:
        if getattr(cls, "_temp_dir", None) is not None:
            cls._temp_dir.cleanup()

    def _run_node(self, script_body: str) -> dict:
        full_script = _NODE_COMMON_HELPERS + "\n" + script_body
        proc = subprocess.run(
            ["node", "-e", full_script, str(self.catpaw_dir)],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        if proc.returncode != 0:
            self.fail(
                f"Node verification script failed (rc={proc.returncode}):\n"
                f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
            )
        lines = [line.strip() for line in proc.stdout.splitlines() if line.strip()]
        self.assertTrue(lines, "Expected JSON result line from Node verification script")
        return json.loads(lines[-1])

    def test_01_guard_extractor_max_mask_and_anti_offset_fallbacks(self) -> None:
        script = r"""
const guardSrc = fs.readFileSync(path.join(catpawDir, 'drpy-guard-extractor.cjs'), 'utf8');
assert.ok(guardSrc.startsWith('/* MARCO_IOS_CATPAW_PATCHED_V2 */'), 'Missing MARCO_IOS_CATPAW_PATCHED_V2 marker');
assert.ok(guardMod.MAX >= 48 * 1024 * 1024, 'MAX ceiling must be >= 48MB');

// 1. deriveFtyNativeMask on synthetic 110000-byte ELF64 with unknown SHA and PT_LOAD mapping
const elfSize = 110000;
const elf = Buffer.alloc(elfSize, 0x00);
// ELF64 LE header
elf[0] = 0x7f; elf[1] = 0x45; elf[2] = 0x4c; elf[3] = 0x46;
elf[4] = 2; elf[5] = 1; elf[6] = 1;
elf.writeBigUInt64LE(64n, 32); // e_phoff = 64
elf.writeUInt16LE(56, 54);     // e_phentsize = 56
elf.writeUInt16LE(1, 56);      // e_phnum = 1
// PT_LOAD covering [0, elfSize)
const ph = 64;
elf.writeUInt32LE(1, ph);                  // p_type = PT_LOAD
elf.writeBigUInt64LE(0n, ph + 8);          // p_offset = 0
elf.writeBigUInt64LE(0n, ph + 16);         // p_vaddr = 0
elf.writeBigUInt64LE(BigInt(elfSize), ph + 32); // p_filesz

const expectedKey = 'MarcoKey2026V';
assert.equal(expectedKey.length, 13);
const expectedMask = 0x5a;
for (let i = 0; i < 13; i++) {
  elf[0x19198 + i] = expectedKey.charCodeAt(i) ^ expectedMask;
}
const derivedMask = guardMod.deriveFtyNativeMask(elf);
assert.equal(derivedMask, expectedMask, 'deriveFtyNativeMask must recover exact 0x5A mask');
const recoveredKey = Buffer.from(
  Array.from({ length: 13 }, (_, i) => elf[0x19198 + i] ^ derivedMask)
).toString('ascii');
assert.equal(recoveredKey, expectedKey, 'XORing ELF slice with derived mask must recover exact 13-byte ASCII key');

// 2. appgz-v1 anti-offset semantic fallback with shifted short[] offsets and PEM-wrapped RSA keys
const privBody = 'MIIE' + 'A'.repeat(620);
const pubBody = 'MIIBIj' + 'B'.repeat(210);
const pemPriv = ['-----BEG', 'IN RSA PRIVA', 'TE KEY-----\n', privBody, '\n-----EN', 'D RSA PRIVA', 'TE KEY-----'].join('');
const pemPub = ['-----BEG', 'IN PUB', 'LIC KEY-----\n', pubBody, '\n-----EN', 'D PUB', 'LIC KEY-----'].join('');
const appgzSig = 'sig_suffix_token_0123456789_abcdefgh';
const appgzUtdid = 'utdid_key_token_0123456789_abcdefghijklmnopq';

const appgzPack = packShortTable(9, [
  { method: '<init>', value: 'https://appgz.marco.test', mask: 0x31 },
  { method: '<init>', value: pemPriv, mask: 0x32 },
  { method: '<init>', value: pemPub, mask: 0x33 },
  { method: '<init>', value: 'okhttp/4.12.0', mask: 0x34 },
  { method: '<init>', value: 'com.marco.appgzdemo', mask: 0x35 },
  { method: '<init>', value: '2.4.1', mask: 0x36 },
  { method: '<init>', value: '2.4.2', mask: 0x37 },
  { method: '<init>', value: '202601', mask: 0x38 },
  { method: '<init>', value: appgzSig, mask: 0x39 },
  { method: '<init>', value: appgzUtdid, mask: 0x3a }
]);
const appgzDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Appgz;',
    shortValues: appgzPack.values,
    methods: [{ name: '<init>', xorCalls: appgzPack.placements }]
  }
]);
const appgzJar = wrapDexAsFtyGuardJar(appgzDex);
const appgzCfg = guardMod.extractKnownPlugin(appgzJar, 'appgz-v1');
assert.equal(appgzCfg.origin, 'https://appgz.marco.test');
assert.equal(appgzCfg.privateKey, privBody);
assert.equal(appgzCfg.publicKey, pubBody);
assert.equal(appgzCfg.signatureSuffix, appgzSig);
assert.equal(appgzCfg.utdidKey, appgzUtdid);
assert.equal(appgzCfg.headers['User-Agent'], 'okhttp/4.12.0');
assert.equal(appgzCfg.headers['PackageName'], 'com.marco.appgzdemo');
assert.equal(appgzCfg.headers['Version'], '2.4.1');
assert.equal(appgzCfg.headers['Ver'], '2.4.2');
assert.equal(appgzCfg.headers['code'], '202601');

// 3. bttwoo-v1 anti-offset semantic fallback with origin shifted from 0:23 to 5:25 and shifted helper UA
const bttOrigin = 'https://bttwoo.marco.test';
const bttPlayKey = 'BttPlayKey0123456789';
const bttUa = 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) MarcoTest/1.0';
const bttPack = packShortTable(5, [
  { method: '<init>', value: bttOrigin, mask: 0x41 },
  { method: 'encodePlayKey', value: bttPlayKey, mask: 0x42 }
]);
const bttHdrPack = packShortTable(7, [
  { method: 'headers', value: bttUa, mask: 0x43 }
]);
const bttDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Bttwoo;',
    shortValues: bttPack.values,
    methods: [
      { name: '<init>', xorCalls: bttPack.placements.filter(p => p.method === '<init>') },
      { name: 'encodePlayKey', xorCalls: bttPack.placements.filter(p => p.method === 'encodePlayKey') }
    ]
  },
  {
    name: 'Lcom/github/catvod/spider/merge/z/Hdr;',
    shortValues: bttHdrPack.values,
    methods: [{ name: 'headers', xorCalls: bttHdrPack.placements }]
  }
]);
const bttJar = wrapDexAsFtyGuardJar(bttDex);
const bttCfg = guardMod.extractKnownPlugin(bttJar, 'bttwoo-v1');
assert.equal(bttCfg.origin, 'https://bttwoo.marco.test/');
assert.equal(bttCfg.playKey, bttPlayKey);
assert.equal(bttCfg.userAgent, bttUa);

console.log(JSON.stringify({ ok: true, derivedMask, appgzOrigin: appgzCfg.origin, bttOrigin: bttCfg.origin }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["derivedMask"], 0x5A)

    def test_02_fty_extractor_shifted_triples_and_fuzzy_class_fallback(self) -> None:
        script = r"""
const ftySrc = fs.readFileSync(path.join(catpawDir, 'drpy-fty-extractor.cjs'), 'utf8');
assert.ok(ftySrc.startsWith('/* MARCO_IOS_CATPAW_PATCHED_V2 */'), 'Missing MARCO_IOS_CATPAW_PATCHED_V2 marker');
const ftyMod = require(path.join(catpawDir, 'drpy-fty-extractor.cjs'));

// 1. nmyswv-v1 (shifted defaultHost + fuzzy lowercase class name resolution)
const nmysPack = packShortTable(17, [
  { method: '<init>', value: 'https://nmyswv.marco.test', mask: 0x29 }
]);
const nmysDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/nmyswv;',
    shortValues: nmysPack.values,
    methods: [{ name: '<init>', xorCalls: nmysPack.placements }]
  }
]);
const nmysRes = ftyMod.extractFty(wrapDexAsFtyGuardJar(nmysDex), 'nmyswv-v1', '');
assert.equal(nmysRes.defaultHost, 'https://nmyswv.marco.test');
assert.equal(nmysRes.origin, 'https://nmyswv.marco.test');

// 2. jpys-v1 (shifted defaultHost, signSuffix, userAgent)
const jpysUa = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 MarcoJpysTest/1.0';
const jpysSign = 'JpysSignSuffixToken0123456789ABCDEFGHIJK';
const jpysPack = packShortTable(13, [
  { method: '<init>', value: 'https://jpys.marco.test', mask: 0x51 },
  { method: 'sign', value: jpysSign, mask: 0x52 },
  { method: 'headers', value: jpysUa, mask: 0x53 }
]);
const jpysDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Jpys;',
    shortValues: jpysPack.values,
    methods: [
      { name: '<init>', xorCalls: jpysPack.placements.filter(p => p.method === '<init>') },
      { name: 'sign', xorCalls: jpysPack.placements.filter(p => p.method === 'sign') },
      { name: 'headers', xorCalls: jpysPack.placements.filter(p => p.method === 'headers') }
    ]
  }
]);
const jpysRes = ftyMod.extractFty(wrapDexAsFtyGuardJar(jpysDex), 'jpys-v1', '');
assert.equal(jpysRes.defaultHost, 'https://jpys.marco.test');
assert.equal(jpysRes.signSuffix, jpysSign);
assert.equal(jpysRes.userAgent, jpysUa);

// 3. appsx-v1 (shifted defaultVerStr, defaultPath, qijiPath, vodPath, uaOk310, uaOk314)
const appsxPack = packShortTable(19, [
  { method: '<init>', value: '3.2.1', mask: 0x61 },
  { method: '<init>', value: '/api.php/app/index', mask: 0x62 },
  { method: '<init>', value: '/api.php/qijiappapi', mask: 0x63 },
  { method: '<init>', value: '/api.php/vod', mask: 0x64 },
  { method: '<init>', value: 'okhttp/3.10.0', mask: 0x65 },
  { method: '<init>', value: 'okhttp/3.14.9', mask: 0x66 }
]);
const appsxDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/AppSx;',
    shortValues: appsxPack.values,
    methods: [{ name: '<init>', xorCalls: appsxPack.placements }]
  }
]);
const appsxRes = ftyMod.extractFty(wrapDexAsFtyGuardJar(appsxDex), 'appsx-v1', 'https://appsx.marco.test');
assert.equal(appsxRes.defaultVerStr, '3.2.1');
assert.equal(appsxRes.qijiPath, '/api.php/qijiappapi');
assert.equal(appsxRes.vodPath, '/api.php/vod');
assert.ok(appsxRes.uaOk310.startsWith('okhttp/'));
assert.equal(appsxRes.origin, 'https://appsx.marco.test');

// 4. jumitv-v1 (shifted scheme, apiPort, rc4Key, detailPath, searchPath, userAgent)
const jumiPack = packShortTable(23, [
  { method: '<init>', value: 'https://', mask: 0x71 },
  { method: '<init>', value: ':8443', mask: 0x72 },
  { method: '<init>', value: '/api/v1/jumi_base', mask: 0x73 },
  { method: '<init>', value: ':8443/play/stream', mask: 0x74 },
  { method: '<init>', value: 'JumiRc4K9', mask: 0x75 },
  { method: '<init>', value: 'okhttp/4.12.0', mask: 0x76 },
  { method: '<init>', value: '/api/v1/detail/info', mask: 0x77 },
  { method: '<init>', value: '/api/v1/search/list', mask: 0x78 }
]);
const jumiDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/JumiTv;',
    shortValues: jumiPack.values,
    methods: [{ name: '<init>', xorCalls: jumiPack.placements }]
  }
]);
const jumiRes = ftyMod.extractFty(wrapDexAsFtyGuardJar(jumiDex), 'jumitv-v1', 'https://jumitv.marco.test');
assert.equal(jumiRes.scheme, 'https://');
assert.equal(jumiRes.apiPort, ':8443');
assert.equal(jumiRes.rc4Key, 'JumiRc4K9');
assert.equal(jumiRes.userAgent, 'okhttp/4.12.0');
assert.equal(jumiRes.detailPath, '/api/v1/detail/info');
assert.equal(jumiRes.searchPath, '/api/v1/search/list');

// 5. hmys-v1 (shifted aesKey, aesIv1, aesIv2, defaultInitUrl, packageName, uaOk412)
const hmysPack = packShortTable(11, [
  { method: '<init>', value: '0123456789abcdef0123456789abcdef', mask: 0x81 },
  { method: '<init>', value: 'iv1_0123456789ab', mask: 0x82 },
  { method: '<init>', value: 'iv2_0123456789ab', mask: 0x83 },
  { method: '<init>', value: 'https://hmys-init.marco.test/v1/cfg', mask: 0x84 },
  { method: '<init>', value: 'https://hmys-v2.marco.test/v2/cfg/init', mask: 0x85 },
  { method: '<init>', value: 'com.marco.hmysdemo', mask: 0x86 },
  { method: '<init>', value: 'okhttp/4.12.0', mask: 0x87 }
]);
const hmysDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Hmys;',
    shortValues: hmysPack.values,
    methods: [{ name: '<init>', xorCalls: hmysPack.placements }]
  }
]);
const hmysRes = ftyMod.extractFty(wrapDexAsFtyGuardJar(hmysDex), 'hmys-v1', '');
assert.equal(hmysRes.aesKey, '0123456789abcdef0123456789abcdef');
assert.equal(hmysRes.packageName, 'com.marco.hmysdemo');
assert.equal(hmysRes.uaOk412, 'okhttp/4.12.0');
assert.ok(
  hmysRes.defaultInitUrl === 'https://hmys-init.marco.test/v1/cfg' ||
  hmysRes.defaultInitUrl === 'https://hmys-v2.marco.test/v2/cfg/init'
);

console.log(JSON.stringify({ ok: true, testedAdapters: ['nmyswv-v1', 'jpys-v1', 'appsx-v1', 'jumitv-v1', 'hmys-v1'] }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(len(res["testedAdapters"]), 5)

    def test_03_wex_extractor_accepts_ftyshinidie_guard_without_wexguard_so(self) -> None:
        script = r"""
const wexSrc = fs.readFileSync(path.join(catpawDir, 'drpy-wex-extractor.cjs'), 'utf8');
assert.ok(wexSrc.startsWith('/* MARCO_IOS_CATPAW_PATCHED_V2 */'), 'Missing MARCO_IOS_CATPAW_PATCHED_V2 marker');
const wexMod = require(path.join(catpawDir, 'drpy-wex-extractor.cjs'));

// 1. Plain literal class inside assets/ftyshinidie.guard (NO wexguard_v8.so, NO wexshinidie.guard)
const plainDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/WexAiIkanBot;',
    methods: [
      {
        name: 'renamedMethod',
        plainStrings: [
          'https://ikanbot.marco.test',
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) MarcoWexTest/1.0'
        ]
      }
    ]
  }
]);
const plainGuardJar = wrapDexAsFtyGuardJar(plainDex);
const plainRes = wexMod.extractWex(plainGuardJar, 'wexikanbot-v1', '');
assert.equal(plainRes.adapter, 'wexikanbot-v1');
assert.equal(plainRes.defaultHost, 'https://ikanbot.marco.test');
assert.equal(plainRes.origin, 'https://ikanbot.marco.test');
assert.equal(plainRes.userAgent, 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) MarcoWexTest/1.0');

// 2. XOR-encrypted short[] table inside assets/ftyshinidie.guard (exercises resolveWexLiteralFallback 3b)
const xorPack = packShortTable(7, [
  { method: 'obf', value: 'https://ikanbot-xor.marco.test', mask: 0x3c },
  { method: 'obf', value: 'Mozilla/5.0 (iPad; CPU OS 18_0) MarcoWexXor/1.0', mask: 0x3d }
]);
const xorDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/WexAiIkanBot;',
    shortValues: xorPack.values,
    methods: [{ name: 'obf', xorCalls: xorPack.placements }]
  }
]);
const xorGuardJar = wrapDexAsFtyGuardJar(xorDex);
const xorRes = wexMod.extractWex(xorGuardJar, 'wexikanbot-v1', '');
assert.equal(xorRes.defaultHost, 'https://ikanbot-xor.marco.test');
assert.equal(xorRes.origin, 'https://ikanbot-xor.marco.test');
assert.equal(xorRes.userAgent, 'Mozilla/5.0 (iPad; CPU OS 18_0) MarcoWexXor/1.0');

console.log(JSON.stringify({ ok: true, plainOrigin: plainRes.origin, xorOrigin: xorRes.origin }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["plainOrigin"], "https://ikanbot.marco.test")
        self.assertEqual(res["xorOrigin"], "https://ikanbot-xor.marco.test")

    def test_04_fy_adapter_redirects_and_catalogue_selectors(self) -> None:
        script = r"""
const fySrc = fs.readFileSync(path.join(catpawDir, 'drpy-fy-adapter.cjs'), 'utf8');
assert.ok(fySrc.startsWith('/* MARCO_IOS_CATPAW_PATCHED_V2 */'), 'Missing MARCO_IOS_CATPAW_PATCHED_V2 marker');
const fyRule = require(path.join(catpawDir, 'drpy-fy-adapter.cjs'));
const depsCode = fs.readFileSync(path.join(catpawDir, 'drpy-dependencies.js'), 'utf8');

const parserA = 'https://parser-a.marco.test/player/mplayer.php';
const parserB = 'https://parser-b.marco.test/player/mplayer.php';
const baseConfig = {
  origin: 'http://fy.marco.test',
  userAgent: 'Mozilla/5.0 MarcoFyTest/1.0',
  parsers: [parserA, parserB],
  parserMap: {
    co: parserA, BBA: parserA, vwnet: parserA, YYNB: parserA, JD4K: parserB,
    JD2K: parserB, qiyi: parserA, bilibili: parserA, qq: parserA, youku: parserA
  }
};
const ruleCode = fyRule(baseConfig);

function mountFySandbox(reqHandler) {
  const store = new Map();
  const sandbox = {
    console,
    Date,
    Math,
    JSON,
    Object,
    Array,
    String,
    Number,
    RegExp,
    Error,
    encodeURIComponent,
    decodeURIComponent,
    __drpy: {},
    local: {
      get: (ns, k) => store.get(ns + ':' + k),
      set: (ns, k, v) => store.set(ns + ':' + k, v),
      delete: (ns, k) => store.delete(ns + ':' + k)
    },
    joinUrl: (base, rel) => new URL(rel, base).href,
    unsupportedFeature: code => {
      sandbox.__drpyUnsupported = code;
      throw new Error(code);
    },
    req: reqHandler
  };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(depsCode, sandbox);
  vm.runInNewContext(ruleCode, sandbox);
  sandbox.rule._install();
  return sandbox;
}

// 1. Multi-hop redirect chain: http://fy.marco.test/ -> https://fy.marco.test/ -> https://www.fy.marco.test/
const hopLog = [];
const moduleItemHtml = `
<html><body>
  <div class="module-item">
    <a href="/voddetail/12345.html" title="星际迷航">
      <img data-original="https://cdn.marco.test/p12345.jpg" alt="星际迷航" />
    </a>
    <span class="module-item-note">HD中字</span>
  </div>
</body></html>`;

const sbRedirect = mountFySandbox((targetUrl) => {
  hopLog.push(targetUrl);
  if (targetUrl === 'http://fy.marco.test/') {
    return { code: 301, headers: { Location: 'https://fy.marco.test/' }, content: '' };
  }
  if (targetUrl === 'https://fy.marco.test/') {
    return { code: 302, headers: { Location: 'https://www.fy.marco.test/' }, content: '' };
  }
  if (targetUrl === 'https://www.fy.marco.test/') {
    return { code: 200, headers: {}, content: moduleItemHtml };
  }
  return { code: 404, headers: {}, content: '' };
});

const homeVod = sbRedirect.__drpy.homeVod();
assert.deepEqual(hopLog, [
  'http://fy.marco.test/',
  'https://fy.marco.test/',
  'https://www.fy.marco.test/'
]);
assert.equal(homeVod.list.length, 1);
assert.equal(homeVod.list[0].vod_id, '12345');
assert.equal(homeVod.list[0].vod_name, '星际迷航');
assert.equal(homeVod.list[0].vod_pic, 'https://cdn.marco.test/p12345.jpg');
assert.equal(homeVod.list[0].vod_remarks, 'HD中字');

// 2. 3-hop chain succeeds, 4th hop fails, cross-domain fails, HTTPS->HTTP downgrade fails
const hop3Log = [];
const sb3Hops = mountFySandbox((targetUrl) => {
  hop3Log.push(targetUrl);
  if (targetUrl === 'http://fy.marco.test/') return { code: 301, headers: { Location: 'https://fy.marco.test/' }, content: '' };
  if (targetUrl === 'https://fy.marco.test/') return { code: 302, headers: { Location: 'https://www.fy.marco.test/' }, content: '' };
  if (targetUrl === 'https://www.fy.marco.test/') return { code: 307, headers: { Location: 'https://www.fy.marco.test/index.html' }, content: '' };
  return { code: 200, headers: {}, content: moduleItemHtml };
});
assert.equal(sb3Hops.__drpy.homeVod().list.length, 1);
assert.equal(hop3Log.length, 4); // initial + 3 redirect hops

const sb4Hops = mountFySandbox((targetUrl) => {
  if (targetUrl === 'http://fy.marco.test/') return { code: 301, headers: { Location: 'https://fy.marco.test/' }, content: '' };
  if (targetUrl === 'https://fy.marco.test/') return { code: 302, headers: { Location: 'https://www.fy.marco.test/' }, content: '' };
  if (targetUrl === 'https://www.fy.marco.test/') return { code: 302, headers: { Location: 'https://www.fy.marco.test/h3' }, content: '' };
  return { code: 302, headers: { Location: 'https://www.fy.marco.test/h4' }, content: '' };
});
assert.throws(() => sb4Hops.__drpy.homeVod(), /drpy_source_unavailable/);

const sbCrossDomain = mountFySandbox(() => ({
  code: 302,
  headers: { Location: 'https://other-host.invalid/' },
  content: ''
}));
assert.throws(() => sbCrossDomain.__drpy.homeVod(), /drpy_source_unavailable/);

const sbDowngrade = mountFySandbox((targetUrl) => {
  if (targetUrl === 'http://fy.marco.test/') return { code: 301, headers: { Location: 'https://fy.marco.test/' }, content: '' };
  return { code: 302, headers: { Location: 'http://www.fy.marco.test/' }, content: '' };
});
assert.throws(() => sbDowngrade.__drpy.homeVod(), /drpy_source_unavailable/);

// 3. Verify catalogue() across .module-card-item, .vodlist_item, and bare a[href*="/voddetail/12345.html"] with data-original
const cases = [
  {
    name: 'module-card-item',
    html: '<div class="module-card-item"><a href="/voddetail/23456.html"><img data-original="https://cdn.marco.test/p23456.jpg" alt="沙丘纪元"/></a><span class="module-item-note">4K</span></div>',
    expectedId: '23456',
    expectedTitle: '沙丘纪元',
    expectedPic: 'https://cdn.marco.test/p23456.jpg',
    expectedRemark: '4K'
  },
  {
    name: 'vodlist_item',
    html: '<li class="vodlist_item"><a href="/voddetail/34567.html" title="深海回响"><img data-original="https://cdn.marco.test/p34567.jpg"/></a><span class="pic-text">更新至12集</span></li>',
    expectedId: '34567',
    expectedTitle: '深海回响',
    expectedPic: 'https://cdn.marco.test/p34567.jpg',
    expectedRemark: '更新至12集'
  },
  {
    name: 'bare-voddetail-anchor',
    html: '<section><a href="/voddetail/12345.html" title="裸链剧集"><img data-original="https://cdn.marco.test/bare12345.jpg"/></a></section>',
    expectedId: '12345',
    expectedTitle: '裸链剧集',
    expectedPic: 'https://cdn.marco.test/bare12345.jpg',
    expectedRemark: ''
  }
];

for (const tc of cases) {
  const sb = mountFySandbox(() => ({ code: 200, headers: {}, content: tc.html }));
  const parsed = sb.__drpy.homeVod().list;
  assert.equal(parsed.length, 1, `Expected 1 item for ${tc.name}`);
  assert.equal(parsed[0].vod_id, tc.expectedId, `vod_id mismatch for ${tc.name}`);
  assert.equal(parsed[0].vod_name, tc.expectedTitle, `vod_name mismatch for ${tc.name}`);
  assert.equal(parsed[0].vod_pic, tc.expectedPic, `vod_pic mismatch for ${tc.name}`);
  assert.equal(parsed[0].vod_remarks, tc.expectedRemark, `vod_remarks mismatch for ${tc.name}`);
}

console.log(JSON.stringify({ ok: true, redirectHopsVerified: hopLog.length, selectorCasesVerified: cases.length + 1 }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["redirectHopsVerified"], 3)
        self.assertEqual(res["selectorCasesVerified"], 4)

    def test_06_v11_host_reset_network_pool_patch(self) -> None:
        host_js = self.catpaw_dir / "host.cjs"
        self.assertTrue(host_js.is_file(), f"Missing patched host.cjs at {host_js}")
        text = host_js.read_text(encoding="utf-8")
        for token in (
            "MARCO_IOS_CATPAW_PATCHED_V2",
            "route === '_reset_network'",
            "destroyMainThreadNetworkPools",
            "__iosDestroyWorkerNetworkPools",
            "marco_reset_network",
            "undici.globalDispatcher.1",
        ):
            self.assertIn(token, text, f"host.cjs missing V11 token: {token}")
        proc = subprocess.run(
            ["node", "--check", str(host_js)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, f"node --check failed on patched host.cjs: {proc.stderr}")

    def test_07_dm84_and_auete_full_semantic_fallbacks(self) -> None:
        script = r"""
const dm84Rule = require(path.join(catpawDir, 'drpy-dm84-adapter.cjs'));
const aueteRule = require(path.join(catpawDir, 'drpy-auete-adapter.cjs'));
const expectedDm84Default = ['https:', '', ['dm84', 'tv'].join('.')].join('/');
const expectedAueteDefault = ['https:', '', ['auete', 'pro'].join('.')].join('/');

// 1. dm84-v1 with obfuscated field names (fields.a1 / fields.b2) via literalFields
const dm84FieldsDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Dm84;',
    literalFields: {
      a1: 'https://dm84.marco.test',
      b2: 'https://jx.marco.test/api/parse'
    }
  }
]);
const dm84FieldsCfg = guardMod.extractKnownPlugin(wrapDexAsFtyGuardJar(dm84FieldsDex), 'dm84-v1');
assert.equal(dm84FieldsCfg.origin, 'https://dm84.marco.test');
assert.equal(dm84FieldsCfg.parser, 'https://jx.marco.test/api/parse');
assert.equal(dm84FieldsCfg.parserOrigin, 'https://jx.marco.test');
assert.ok(dm84Rule(dm84FieldsCfg).includes('dm84.marco.test'));

// 2. dm84-v1 with XOR <clinit> table and arbitrary method names (no literalFields)
const dm84XorPack = packShortTable(11, [
  { method: '<init>', value: 'https://dm84-xor.marco.test', mask: 0x2b },
  { method: 'p', value: 'https://jx-xor.marco.test/parse', mask: 0x2c },
  { method: 'h', value: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) MarcoDm84/2.0', mask: 0x2d }
]);
const dm84XorDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/DM84Spider;',
    shortValues: dm84XorPack.values,
    methods: [
      { name: '<init>', xorCalls: dm84XorPack.placements.filter(p => p.method === '<init>') },
      { name: 'p', xorCalls: dm84XorPack.placements.filter(p => p.method === 'p') },
      { name: 'h', xorCalls: dm84XorPack.placements.filter(p => p.method === 'h') }
    ]
  }
]);
const dm84XorCfg = guardMod.extractKnownPlugin(wrapDexAsFtyGuardJar(dm84XorDex), 'dm84-v1');
assert.equal(dm84XorCfg.origin, 'https://dm84-xor.marco.test');
assert.equal(dm84XorCfg.parser, 'https://jx-xor.marco.test/parse');
assert.equal(dm84XorCfg.userAgent, 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) MarcoDm84/2.0');

// 3. dm84-v1 with empty/obfuscated class missing origin -> defaults cleanly to dm84.tv without throwing
const dm84EmptyDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Dm84;',
    methods: [{ name: 'a', plainStrings: ['not-a-url', 'foo'] }]
  }
]);
const dm84DefaultCfg = guardMod.extractKnownPlugin(wrapDexAsFtyGuardJar(dm84EmptyDex), 'dm84-v1');
assert.equal(dm84DefaultCfg.origin, expectedDm84Default);
assert.equal(dm84DefaultCfg.parser, expectedDm84Default + '/');
assert.ok(dm84Rule(dm84DefaultCfg).includes(expectedDm84Default));

// 4. auete-v1 with fuzzy class, multiple <init> & playerContent overloads, and XOR constants
const aueteXorPack = packShortTable(5, [
  { method: '<init>', value: 'https://auete-xor.marco.test', mask: 0x47 },
  { method: 'playerContent', value: 'https://media.marco.test/hls/v1/', mask: 0x48 }
]);
const aueteMultiDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/AuetePro;',
    shortValues: aueteXorPack.values,
    methods: [
      { name: '<init>', protoIdx: 0, plainStrings: ['noop'] },
      { name: '<init>', protoIdx: 2, xorCalls: aueteXorPack.placements.filter(p => p.method === '<init>') },
      { name: 'playerContent', protoIdx: 0, plainStrings: ['fallback'] },
      { name: 'playerContent', protoIdx: 2, xorCalls: aueteXorPack.placements.filter(p => p.method === 'playerContent') }
    ]
  }
]);
const aueteCfg = guardMod.extractKnownPlugin(wrapDexAsFtyGuardJar(aueteMultiDex), 'auete-v1');
assert.equal(aueteCfg.origin, 'https://auete-xor.marco.test');
assert.equal(aueteCfg.mediaBase, 'https://media.marco.test/hls/v1/');
assert.ok(aueteRule(aueteCfg).includes('auete-xor.marco.test'));

// 5. auete-v1 with missing origin -> defaults cleanly to auete.pro without guard_artifact_invalid
const aueteEmptyDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/Auete;',
    methods: [{ name: 'init', plainStrings: ['empty'] }]
  }
]);
const aueteDefaultCfg = guardMod.extractKnownPlugin(wrapDexAsFtyGuardJar(aueteEmptyDex), 'auete-v1');
assert.equal(aueteDefaultCfg.origin, expectedAueteDefault);
assert.equal(aueteDefaultCfg.mediaBase, expectedAueteDefault + '/');
assert.ok(aueteRule(aueteDefaultCfg).includes(expectedAueteDefault));

console.log(JSON.stringify({ ok: true, dm84Default: dm84DefaultCfg.origin, aueteDefault: aueteDefaultCfg.origin }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])

    def test_08_kanqiu_and_wexkanqiu_multidex_merge_and_default_origin(self) -> None:
        script = r"""
const ftyMod = require(path.join(catpawDir, 'drpy-fty-extractor.cjs'));
const wexMod = require(path.join(catpawDir, 'drpy-wex-extractor.cjs'));
const expectedKanqiuDefault = ['http:', '', ['www', '88kanqiu', 'live'].join('.')].join('/');

// 1. kanqiu-v1 in classes2.dex (Multi-DEX!) + fuzzy class name + CSS selectors vs real xxteaKey + merge/* XOR helper in classes3.dex
const stubDex1 = buildSyntheticDex([
  { name: 'Lcom/github/catvod/spider/DummyStub;', methods: [{ name: 'a', plainStrings: ['stub'] }] }
]);
const kqPack = packShortTable(9, [
  { method: 'categoryContent', value: '.list-group-item.active', mask: 0x33 },
  { method: 'categoryContent', value: 'a[href*="/match/"]', mask: 0x34 },
  { method: 'categoryContent', value: 'match/([0-9]+)/live', mask: 0x35 },
  { method: 'playerContent', value: 'KanQiuSecret2026V2Key!', mask: 0x36 }
]);
const kqDex2 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/KanQiuLive;',
    shortValues: kqPack.values,
    methods: [
      { name: 'categoryContent', xorCalls: kqPack.placements.filter(p => p.method === 'categoryContent') },
      { name: 'playerContent', xorCalls: kqPack.placements.filter(p => p.method === 'playerContent') }
    ]
  }
]);
const kqMergePack = packShortTable(4, [
  { method: 'cfg', value: 'https://kanqiu-merge.marco.test', mask: 0x37 },
  { method: 'cfg', value: 'Mozilla/5.0 (X11; Linux x86_64) MarcoKanQiu/2.0', mask: 0x38 }
]);
const kqDex3 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/merge/k/NetHelper;',
    shortValues: kqMergePack.values,
    methods: [{ name: 'cfg', xorCalls: kqMergePack.placements }]
  }
]);
const kqMultiJar = wrapMultiDexAsFtyGuardJar([stubDex1, kqDex2, kqDex3]);
const kqRes = ftyMod.extractFty(kqMultiJar, 'kanqiu-v1', '');
assert.equal(kqRes.origin, 'https://kanqiu-merge.marco.test');
assert.equal(kqRes.defaultHost, 'https://kanqiu-merge.marco.test');
assert.equal(kqRes.xxteaKey, 'KanQiuSecret2026V2Key!', 'CSS selectors/regexes must never be mistaken for xxteaKey');
assert.equal(kqRes.userAgent, 'Mozilla/5.0 (X11; Linux x86_64) MarcoKanQiu/2.0');

// 2. kanqiu-v1 with missing origin in classes2.dex -> defaults cleanly to 88kanqiu.live
const kqEmptyJar = wrapMultiDexAsFtyGuardJar([
  stubDex1,
  buildSyntheticDex([
    {
      name: 'Lcom/github/catvod/spider/Kanqiu;',
      methods: [{ name: 'init', plainStrings: ['.list-group-item', 'KanQiuFallbackKey99'] }]
    }
  ])
]);
const kqDefaultRes = ftyMod.extractFty(kqEmptyJar, 'kanqiu-v1', '');
assert.equal(kqDefaultRes.origin, expectedKanqiuDefault);
assert.equal(kqDefaultRes.defaultHost, expectedKanqiuDefault);

// 3. wexkanqiu-v1 in classes2.dex with non-16/24/32 xxteaKey (10 chars), defaultPic separated from defaultHost,
// and missing site host defaulting cleanly to 88kanqiu.live
const wexKqDex2 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/SportAiKanqiu;',
    methods: [
      {
        name: 'categoryContent',
        plainStrings: ['https://cdn.marco.test/static/logo.png', '.list-group-item']
      },
      {
        name: 'playerContent',
        plainStrings: ['WexKey10Ab', 'a[href*="/match/"]']
      }
    ]
  }
]);
const wexKqJar = buildStoredZip([
  { name: 'classes.dex', data: stubDex1 },
  { name: 'classes2.dex', data: wexKqDex2 }
]);
const wexKqRes = wexMod.extractWex(wexKqJar, 'wexkanqiu-v1', '');
assert.equal(wexKqRes.origin, expectedKanqiuDefault, 'defaultPic .png must not be mistaken for defaultHost/origin');
assert.equal(wexKqRes.defaultHost, expectedKanqiuDefault);
assert.equal(wexKqRes.defaultPic, 'https://cdn.marco.test/static/logo.png');
assert.equal(wexKqRes.xxteaKey, 'WexKey10Ab', 'Non-16/24/32 xxteaKey length must be accepted');
assert.equal(wexKqRes.filtersJson, '{}');

// 4. wexduoduo-v1 with XOR-encrypted merge/* remote helper in classes2.dex
const remotePack = packShortTable(6, [
  { method: '<clinit>', value: 'https://wex-api.marco.test/api0.txt', mask: 0x55 },
  { method: '<clinit>', value: 'https://wex-api.marco.test/api1.txt', mask: 0x56 },
  { method: 'dec', value: 'AES/CBC/PKCS5Padding', mask: 0x57 },
  { method: 'dec', value: '0123456789abcdef', mask: 0x58 },
  { method: 'dec', value: 'fedcba9876543210', mask: 0x59 }
]);
const wexDdDex1 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/AiNewDuoDuo;',
    methods: [{ name: '<init>', plainStrings: ['duoduoKey'] }]
  }
]);
const wexDdDex2 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/merge/z9/RemoteCfg;',
    shortValues: remotePack.values,
    methods: [
      { name: 'initUrls', xorCalls: remotePack.placements.filter(p => p.method === '<clinit>') },
      { name: 'dec', xorCalls: remotePack.placements.filter(p => p.method === 'dec') }
    ]
  }
]);
const wexDdRes = wexMod.extractWex(wrapMultiDexAsFtyGuardJar([wexDdDex1, wexDdDex2]), 'wexduoduo-v1', '');
assert.equal(wexDdRes.apiTxt0, 'https://wex-api.marco.test/api0.txt');
assert.equal(wexDdRes.apiTxt1, 'https://wex-api.marco.test/api1.txt');
assert.equal(wexDdRes.remoteAesKey, '0123456789abcdef');
assert.equal(wexDdRes.remoteAesIv, 'fedcba9876543210');
assert.equal(wexDdRes.origin, 'https://wex-api.marco.test');

console.log(JSON.stringify({ ok: true, kqOrigin: kqRes.origin, wexKqDefault: wexKqRes.origin, ddOrigin: wexDdRes.origin }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])

    def test_09_zip_shared_budget_signing_block_and_duplicate_entries(self) -> None:
        script = r"""
// 1. Shared-budget multi-probe on a large (~36MB) ZIP archive must NEVER double-count across probes
const bigBlob = Buffer.alloc(18 * 1024 * 1024, 0x41);
const probeZip = buildStoredZip([
  { name: 'assets/blob1.dat', data: bigBlob },
  { name: 'assets/blob2.dat', data: bigBlob },
  { name: 'assets/target_a.txt', data: Buffer.from('alpha') },
  { name: 'assets/target_b.txt', data: Buffer.from('beta') }
]);
const sharedBudget = { bytes: 0, entries: 0 };
// 4 missing probes + 2 hit probes = 6 scans of a 36MB archive (would be 216MB > 128MB if double-counted!)
for (const miss of ['assets/missing1', 'assets/missing2', 'assets/missing3', 'assets/missing4']) {
  assert.throws(() => guardMod.zipMember(probeZip, miss, sharedBudget), /invalid_artifact/);
}
assert.equal(guardMod.zipMember(probeZip, 'assets/target_a.txt', sharedBudget).toString('utf8'), 'alpha');
assert.equal(guardMod.zipMember(probeZip, 'assets/target_b.txt', sharedBudget).toString('utf8'), 'beta');
assert.equal(sharedBudget.seenZipOffsets.size, 1, 'Outer archive must be accounted for exactly once');
assert.equal(sharedBudget.entries, 4, 'Entry count must not be double-counted across probes');
assert.ok(sharedBudget.bytes < 40 * 1024 * 1024, 'Uncompressed bytes must be counted once');

// 2. APK Signing Block before CD + trailing gap after CD + duplicate non-target entries (repacked APK)
const apkZip = buildStoredZipWithOptions(
  [
    { name: 'META-INF/MANIFEST.MF', data: Buffer.from('Manifest-Version: 1.0\n') },
    { name: 'META-INF/MANIFEST.MF', data: Buffer.from('Manifest-Version: 1.0\n') },
    { name: 'assets/ok.txt', data: Buffer.from('repacked-ok') }
  ],
  {
    signingBlockBeforeCd: Buffer.from('APK Sig Block 42'.repeat(8)),
    gapAfterCd: Buffer.alloc(32, 0x00)
  }
);
assert.equal(guardMod.zipMember(apkZip, 'assets/ok.txt').toString('utf8'), 'repacked-ok');

// 3. Ambiguous duplicate TARGET entry must still be rejected
assert.throws(() => guardMod.zipMember(apkZip, 'META-INF/MANIFEST.MF'), /invalid_artifact/);

console.log(JSON.stringify({ ok: true, budgetBytes: sharedBudget.bytes, seenZips: sharedBudget.seenZipOffsets.size }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["seenZips"], 1)

    def test_10_t4_apptt_and_fy_extractor_and_adapter_fallbacks(self) -> None:
        script = r"""
const t4Ext = require(path.join(catpawDir, 'drpy-t4-extractor.cjs'));
const t4Rule = require(path.join(catpawDir, 'drpy-t4-adapter.cjs'));
const appttExt = require(path.join(catpawDir, 'drpy-apptt-extractor.cjs'));
const fyExt = require(path.join(catpawDir, 'drpy-fy-extractor.cjs'));
const fyRule = require(path.join(catpawDir, 'drpy-fy-adapter.cjs'));

// 1. drpy-t4-extractor.cjs: multi-DEX JAR without native .so + plain JSON with extra keys + plain URL
const dummyDex = buildSyntheticDex([{ name: 'Lcom/marco/Stub;', methods: [{ name: 'a', plainStrings: ['x'] }] }]);
const noNativeJar = buildStoredZip([
  { name: 'classes.dex', data: dummyDex },
  { name: 'classes2.dex', data: dummyDex }
]);
const t4CfgJson = t4Ext.extractT4(noNativeJar, JSON.stringify({
  siteUrl: 'https://t4-new.marco.test/api.php/provide/vod',
  type: '4',
  name: 'ExtraNameIgnored',
  danmu: true,
  ua: 'MarcoT4Agent/2.0'
}));
assert.equal(t4CfgJson.origin, 'https://t4-new.marco.test');
assert.equal(t4CfgJson.type, 4);
assert.equal(t4CfgJson.userAgent, 'MarcoT4Agent/2.0');

const t4CfgUrl = t4Ext.extractT4(noNativeJar, 'https://t4-plain.marco.test/t4');
assert.equal(t4CfgUrl.origin, 'https://t4-plain.marco.test');

// 2. drpy-t4-adapter.cjs: relaxed origin check (http->https upgrade & redirected host) + code:0 + filters + array url + parse:2 + custom schemes
const redirectedRuleCode = t4Rule({
  ...t4CfgJson,
  origin: 'http://t4-old.marco.test'
});
assert.ok(redirectedRuleCode.includes('t4-new.marco.test'));
const sameSchemeRedirectRule = t4Rule({
  ...t4CfgJson,
  origin: 'https://t4-other.marco.test'
});
assert.ok(sameSchemeRedirectRule.includes('filterable:1'));

const seenReqUrls = [];
const t4Sandbox = {
  console, Date, Math, JSON, Object, Array, String, Number, RegExp, Error,
  encodeURIComponent, decodeURIComponent,
  __drpy: {},
  joinUrl: (base, rel) => new URL(rel, base).href,
  pdfa: () => [],
  pdfh: html => String(html).replace(/<[^>]+>/g, ''),
  unsupportedFeature: code => { throw new Error(code); },
  req: (targetUrl) => {
    seenReqUrls.push(targetUrl);
    if (targetUrl.includes('filter=true')) {
      return {
        code: 200,
        content: JSON.stringify({
          code: 0,
          class: [{ type_id: '1', type_name: '电影' }],
          filters: { '1': [{ key: 'area', name: '地区', value: [{ n: '国产', v: 'cn' }] }] },
          list: [{ vod_id: '101', vod_name: '测试影片', vod_pic: '' }]
        })
      };
    }
    if (targetUrl.includes('ac=detail')) {
      return {
        code: 200,
        content: JSON.stringify({
          code: '0',
          page: 1, pagecount: 1, limit: 20, total: 1,
          list: [{ vod_id: '102', vod_name: '筛选结果', vod_pic: '' }]
        })
      };
    }
    if (targetUrl.includes('play=arr')) {
      return {
        code: 200,
        content: JSON.stringify({
          code: 0,
          parse: 2,
          url: ['原画', 'https://cdn.marco.test/4k.m3u8', '高清', 'https://cdn.marco.test/hd.m3u8']
        })
      };
    }
    if (targetUrl.includes('play=mm')) {
      return { code: 200, content: JSON.stringify({ code: 0, parse: 0, url: 'mmshare://share_token_1' }) };
    }
    if (targetUrl.includes('play=push')) {
      return { code: 200, content: JSON.stringify({ code: 0, parse: 0, url: 'push://https://pan.quark.cn/s/xyz123' }) };
    }
    return { code: 404, content: '' };
  }
};
t4Sandbox.globalThis = t4Sandbox;
vm.runInNewContext(redirectedRuleCode, t4Sandbox);
t4Sandbox.rule._install();

const homeRes = t4Sandbox.__drpy.home();
assert.equal(homeRes.class.length, 1);
assert.ok(homeRes.filters['1'] && homeRes.filters['1'].length === 1, 'T4 home() must pass through server filters');

const catRes = t4Sandbox.__drpy.category('1', 1, true, { area: 'cn', year: '2026' });
assert.equal(catRes.list.length, 1);
const catUrl = seenReqUrls.find(u => u.includes('ac=detail'));
assert.ok(catUrl.includes('ext='), 'T4 category() must forward filter params instead of throwing drpy_filter_not_supported');

const playArr = t4Sandbox.__drpy.play('line1', 'arr');
assert.equal(playArr.parse, 2);
assert.equal(playArr.url, 'https://cdn.marco.test/4k.m3u8');
assert.ok(Array.isArray(playArr.urls) && playArr.urls.length === 4);

const playMm = t4Sandbox.__drpy.play('line1', 'mm');
assert.equal(playMm.url, 'mmshare://share_token_1');

const playPush = t4Sandbox.__drpy.play('line1', 'push');
assert.equal(playPush.url, 'push://https://pan.quark.cn/s/xyz123');

// 3. drpy-apptt-extractor.cjs: null native .so + Multi-DEX (AppTT in classes2.dex) + plain URL ext
const appttPack = packShortTable(8, [
  { method: '<init>', value: 'okhttp/4.12.0', mask: 0x61 },
  { method: 'sign', value: 'AppTTSignSecretKey_0123456789ABCDEFGH', mask: 0x62 }
]);
const appttDex2 = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/AppTT;',
    shortValues: appttPack.values,
    methods: [
      { name: '<init>', xorCalls: appttPack.placements.filter(p => p.method === '<init>') },
      { name: 'sign', xorCalls: appttPack.placements.filter(p => p.method === 'sign') }
    ]
  }
]);
const appttJar = wrapMultiDexAsFtyGuardJar([dummyDex, appttDex2]);
const appttCfg = appttExt.extractAppTT(appttJar, 'https://apptt.marco.test/api/');
assert.equal(appttCfg.origin, 'https://apptt.marco.test');
assert.equal(appttCfg.api, 'https://apptt.marco.test/api');
assert.equal(appttCfg.signKey, 'AppTTSignSecretKey_0123456789ABCDEFGH');
assert.equal(appttCfg.userAgent, 'okhttp/4.12.0');

// 4. drpy-fy-extractor.cjs: Multi-DEX (Fy in classes2.dex) + merge/* XOR constants + relaxed normalizeConfig
const fyMergePack = packShortTable(3, [
  { method: 'cfg', value: 'https://fy-xor.marco.test', mask: 0x71 },
  { method: 'cfg', value: 'https://parser-xor.marco.test/player/mplayer.php', mask: 0x72 },
  { method: 'cfg', value: 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0) MarcoFyXor/2.0', mask: 0x73 }
]);
const fyDex2 = buildSyntheticDex([
  { name: 'Lcom/github/catvod/spider/Fy;', methods: [{ name: 'init', plainStrings: ['stub'] }] },
  {
    name: 'Lcom/github/catvod/spider/merge/f/FyHelper;',
    shortValues: fyMergePack.values,
    methods: [{ name: 'cfg', xorCalls: fyMergePack.placements }]
  }
]);
const fyCfg = fyExt.extractFy(wrapMultiDexAsFtyGuardJar([dummyDex, fyDex2]));
assert.equal(fyCfg.origin, 'https://fy-xor.marco.test');
assert.equal(fyCfg.parsers[0], 'https://parser-xor.marco.test/player/mplayer.php');
assert.equal(fyCfg.userAgent, 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0) MarcoFyXor/2.0');
assert.ok(fyRule(fyCfg).includes('fy-xor.marco.test'));

const relaxedFyNorm = fyExt.normalizeConfig({
  origin: 'https://fy-relaxed.marco.test/index.html',
  parsers: ['https://custom-jx.marco.test/jx?url='],
  parserMap: { co: 'https://custom-jx.marco.test/jx?url=' },
  extraDebugKey: 'ignored'
});
assert.equal(relaxedFyNorm.origin, 'https://fy-relaxed.marco.test');
assert.equal(relaxedFyNorm.parserMap.JD4K, 'https://custom-jx.marco.test/jx?url=');

console.log(JSON.stringify({ ok: true, t4Origin: t4CfgJson.origin, appttApi: appttCfg.api, fyOrigin: fyCfg.origin }));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])

    def test_11_bilibili_412_self_healing_in_drpy_http_and_fetch(self) -> None:
        script = r"""
const http = require('node:http');
const net = require('node:net');

(async () => {
  // Real local HTTP server simulating api.bilibili.com returning 412 on first try, 200 on retry
  const fetchLogs = [];
  const drpyLogs = [];
  const server = http.createServer((req, res) => {
    const entry = {
      url: req.url,
      cookie: req.headers['cookie'] || '',
      referer: req.headers['referer'] || '',
      ua: req.headers['user-agent'] || ''
    };
    if (req.url.startsWith('/fetch-test')) {
      fetchLogs.push(entry);
      if (fetchLogs.length === 1) {
        res.writeHead(412, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ code: -412, message: 'risk control' }));
      } else {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ code: 0, attempt: fetchLogs.length }));
      }
      return;
    }
    if (req.url.startsWith('/drpy-test')) {
      drpyLogs.push(entry);
      if (drpyLogs.length === 1) {
        res.writeHead(412, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ code: -412, message: 'risk control' }));
      } else {
        res.writeHead(200, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ code: 0, attempt: drpyLogs.length }));
      }
      return;
    }
    res.writeHead(404);
    res.end();
  });

  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;

  try {
    // --- Part 1: fetch.cjs ---
    delete globalThis.__marcoIosBiliFingerprint;
    const fetchMod = require(path.join(catpawDir, 'fetch.cjs'));
    const fetchFn = fetchMod.default || fetchMod;
    const localBiliAgent = new http.Agent();
    localBiliAgent.createConnection = (_opts, cb) => net.createConnection({ host: '127.0.0.1', port }, cb);

    const resp1 = await fetchFn('http://api.bilibili.com/fetch-test/nav', {
      agent: localBiliAgent,
      headers: {
        Cookie: 'SESSDATA=user_secret_sess_1; bili_jct=csrf_abc',
        'User-Agent': 'okhttp/4.12.0'
      }
    });
    assert.equal(resp1.status, 200, 'fetch.cjs must self-heal HTTP 412 with automatic one-time retry');
    const body1 = await resp1.json();
    assert.equal(body1.attempt, 2);
    assert.equal(fetchLogs.length, 2);

    const extractBuvid3 = ck => (/(?:^|;\s*)buvid3=([^;]+)/i.exec(ck) || [])[1] || '';
    const extractBNut = ck => (/(?:^|;\s*)b_nut=([^;]+)/i.exec(ck) || [])[1] || '';

    for (const log of fetchLogs) {
      assert.ok(log.cookie.includes('SESSDATA=user_secret_sess_1'), 'SESSDATA must be strictly preserved');
      assert.ok(log.cookie.includes('bili_jct=csrf_abc'), 'Existing user cookies must be preserved');
      assert.ok(extractBuvid3(log.cookie).endsWith('infoc'), 'buvid3 must end with infoc');
      assert.ok(/^\d{9,}$/.test(extractBNut(log.cookie)), 'b_nut must be unix epoch seconds');
      assert.equal(log.referer, 'https://www.bilibili.com/');
      assert.ok(log.ua.includes('Chrome/') && !log.ua.includes('okhttp/'), 'Desktop browser UA must be injected');
    }
    assert.notEqual(
      extractBuvid3(fetchLogs[0].cookie),
      extractBuvid3(fetchLogs[1].cookie),
      'buvid3 fingerprint must rotate on HTTP 412 retry'
    );

    // Subsequent request reuses persisted rotated fingerprint
    const resp2 = await fetchFn('http://api.bilibili.com/fetch-test/nav2', {
      agent: localBiliAgent,
      headers: { Cookie: 'SESSDATA=user_secret_sess_1' }
    });
    assert.equal(resp2.status, 200);
    assert.equal(fetchLogs.length, 3);
    assert.equal(extractBuvid3(fetchLogs[2].cookie), extractBuvid3(fetchLogs[1].cookie), 'Fingerprint must persist in process');

    // --- Part 2: drpy-http.cjs ---
    delete globalThis.__marcoIosBiliFingerprint;
    const origHttpRequest = http.request;
    const dns = require('node:dns');
    const origDnsLookup = dns.lookup;
    dns.lookup = (host, opts, cb) => {
      const fn = typeof opts === 'function' ? opts : cb;
      if (host === 'api.bilibili.com') {
        if (opts && opts.all) return fn(null, [{ address: '1.1.1.1', family: 4 }]);
        return fn(null, '1.1.1.1', 4);
      }
      return origDnsLookup(host, opts, cb);
    };
    http.request = (target, opts, cb) => {
      const rewritten = new URL(target.toString());
      rewritten.hostname = '127.0.0.1';
      rewritten.port = String(port);
      const cleanOpts = { ...opts };
      delete cleanOpts.lookup;
      return origHttpRequest.call(http, rewritten, cleanOpts, cb);
    };
    try {
      const { SourceHttp } = require(path.join(catpawDir, 'drpy-http.cjs'));
      const { MAX_RESULT } = require(path.join(catpawDir, 'drpy-schema.cjs'));
      const sh = new SourceHttp({
        origin: 'http://api.bilibili.com',
        headers: { Cookie: 'SESSDATA=drpy_sess_42' },
        requestTimeoutMs: 5000
      });
      const sab = new SharedArrayBuffer(MAX_RESULT + 16);
      const state = new Int32Array(sab, 0, 4);
      sh.receive({
        kind: 'http',
        id: 1,
        buffer: sab,
        url: 'http://api.bilibili.com/drpy-test/space',
        options: { headers: { 'User-Agent': 'okhttp/3.14.9' } },
        deadline: Date.now() + 5000
      });
      await new Promise((resolve, reject) => {
        const start = Date.now();
        const poll = () => {
          if (Atomics.load(state, 0) !== 0) return resolve();
          if (Date.now() - start > 4000) return reject(new Error('drpy-http timeout'));
          setTimeout(poll, 10);
        };
        poll();
      });
      assert.equal(Atomics.load(state, 0), 1, 'drpy-http must succeed after 412 self-healing retry');
      const len = Atomics.load(state, 1);
      const payload = JSON.parse(Buffer.from(sab, 16, len).toString('utf8'));
      assert.equal(payload.code, 200);
      assert.equal(drpyLogs.length, 2);
      assert.ok(drpyLogs[0].cookie.includes('SESSDATA=drpy_sess_42'));
      assert.ok(drpyLogs[1].cookie.includes('SESSDATA=drpy_sess_42'));
      assert.ok(extractBuvid3(drpyLogs[0].cookie).endsWith('infoc'));
      assert.notEqual(extractBuvid3(drpyLogs[0].cookie), extractBuvid3(drpyLogs[1].cookie));
      assert.equal(drpyLogs[0].referer, 'https://www.bilibili.com/');
      assert.ok(drpyLogs[0].ua.includes('Chrome/'));
      sh.close();
    } finally {
      http.request = origHttpRequest;
      dns.lookup = origDnsLookup;
    }

    console.log(JSON.stringify({ ok: true, fetchAttempts: fetchLogs.length, drpyAttempts: drpyLogs.length }));
  } finally {
    server.close();
  }
})().catch(err => {
  console.error(err);
  process.exit(1);
});
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["fetchAttempts"], 3)
        self.assertEqual(res["drpyAttempts"], 2)

    def test_12_node_check_all_patched_cjs_files(self) -> None:
        cjs_files = sorted(self.catpaw_dir.glob("*.cjs"))
        self.assertGreaterEqual(len(cjs_files), 20, "Expected >= 20 synced .cjs files in staged catpaw dir")
        expected_patched = {
            "host.cjs",
            "drpy-http.cjs",
            "fetch.cjs",
            "drpy-wex-pan-adapter.cjs",
            "drpy-fty-pan-adapter.cjs",
            "drpy-guard-extractor.cjs",
            "drpy-fty-extractor.cjs",
            "drpy-t4-extractor.cjs",
            "drpy-t4-adapter.cjs",
            "drpy-apptt-extractor.cjs",
            "drpy-fy-extractor.cjs",
            "drpy-wex-extractor.cjs",
            "drpy-fy-adapter.cjs",
        }
        for cjs in cjs_files:
            proc = subprocess.run(
                ["node", "--check", str(cjs)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, f"node --check failed on {cjs.name}: {proc.stderr}")
            if cjs.name in expected_patched:
                head = cjs.read_text(encoding="utf-8")[:128]
                self.assertIn(
                    "MARCO_IOS_CATPAW_PATCHED_V2",
                    head,
                    f"{cjs.name} missing MARCO_IOS_CATPAW_PATCHED_V2 header marker",
                )

    def test_13_relaxed_shifted_ext_and_dynamic_elf_rc4_key_scan(self) -> None:
        script = r"""
const t4Ext = require(path.join(catpawDir, 'drpy-t4-extractor.cjs'));
const appttExt = require(path.join(catpawDir, 'drpy-apptt-extractor.cjs'));

// 0. Exports contract
assert.equal(typeof guardMod.readElfSliceSafe, 'function', 'readElfSliceSafe must be exported');
assert.equal(typeof t4Ext.resolveShiftedExtWithNativeScan, 'function', 'resolveShiftedExtWithNativeScan must be exported');

function encodeShiftedExt(plain, keyBuf) {
  let shifted = '';
  for (let i = 0; i < plain.length; i++) {
    shifted += String.fromCharCode((plain.charCodeAt(i) + 2) & 65535);
  }
  const cipher = t4Ext.rc4(Buffer.from(shifted, 'utf8'), keyBuf);
  return cipher.toString('base64');
}

function buildCompactElfWithRodata(rodataBytes) {
  // Compact ELF64 (< 0x191a5 bytes) with valid .shstrtab and .rodata section headers
  const shstrtab = Buffer.from('\0.shstrtab\0.rodata\0', 'latin1');
  const rodataOff = 0x200;
  const shstrOff = rodataOff + Math.max(256, rodataBytes.length + 64);
  const shoff = (shstrOff + shstrtab.length + 15) & ~15;
  const totalSize = shoff + 3 * 64;
  const elf = Buffer.alloc(totalSize, 0x00);

  // ELF64 LE header (aarch64)
  elf[0] = 0x7f; elf[1] = 0x45; elf[2] = 0x4c; elf[3] = 0x46;
  elf[4] = 2; elf[5] = 1; elf[6] = 1;
  elf.writeUInt16LE(183, 18); // EM_AARCH64
  elf.writeBigUInt64LE(64n, 32); // e_phoff
  elf.writeBigUInt64LE(BigInt(shoff), 40); // e_shoff
  elf.writeUInt16LE(64, 52); // e_ehsize
  elf.writeUInt16LE(56, 54); // e_phentsize
  elf.writeUInt16LE(1, 56);  // e_phnum
  elf.writeUInt16LE(64, 58); // e_shentsize
  elf.writeUInt16LE(3, 60);  // e_shnum (NULL, .shstrtab, .rodata)
  elf.writeUInt16LE(1, 62);  // e_shstrndx = 1

  // Single PT_LOAD covering the compact ELF
  elf.writeUInt32LE(1, 64);
  elf.writeBigUInt64LE(0n, 64 + 8);
  elf.writeBigUInt64LE(0n, 64 + 16);
  elf.writeBigUInt64LE(BigInt(totalSize), 64 + 32);
  elf.writeBigUInt64LE(BigInt(totalSize), 64 + 40);

  rodataBytes.copy(elf, rodataOff);
  shstrtab.copy(elf, shstrOff);

  // Section 1: .shstrtab (SHT_STRTAB = 3)
  const s1 = shoff + 64;
  elf.writeUInt32LE(1, s1); // ".shstrtab"
  elf.writeUInt32LE(3, s1 + 4);
  elf.writeBigUInt64LE(BigInt(shstrOff), s1 + 24);
  elf.writeBigUInt64LE(BigInt(shstrtab.length), s1 + 32);

  // Section 2: .rodata (SHT_PROGBITS = 1)
  const s2 = shoff + 128;
  elf.writeUInt32LE(11, s2); // ".rodata"
  elf.writeUInt32LE(1, s2 + 4);
  elf.writeBigUInt64LE(BigInt(rodataOff), s2 + 24);
  elf.writeBigUInt64LE(BigInt(rodataBytes.length), s2 + 32);

  assert.ok(elf.length < 0x191a5, 'Compact ELF must be smaller than 0x191a5 to test non-fixed-offset scanning');
  return elf;
}

// 1. Relaxed decodeShiftedExt: fty_0_0_ prefix, embedded whitespace/newlines, URL-safe -/_, missing '=' padding, non-canonical trailing bits
const keyA = Buffer.from('RelocKey2026A', 'ascii');
assert.equal(keyA.length, 13);
const samplePlain = 'https://guangying.marco.test/api.php/app/';
const canonicalB64 = encodeShiftedExt(samplePlain, keyA);
const urlSafeNoPad = canonicalB64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const messyExt = '  fty_0_0_' + urlSafeNoPad.slice(0, 12) + '\r\n  ' + urlSafeNoPad.slice(12) + ' \n';
assert.equal(t4Ext.decodeShiftedExt(messyExt, keyA), samplePlain, 'decodeShiftedExt must tolerate fty_0_0_, whitespace, URL-safe base64, and omitted padding');

// Non-canonical trailing padding bits (flip a low padding bit on a 2-char remainder so canonical re-encode differs)
const shortPlain = 'https://a.marco.test/v'; // length 22 -> 22 bytes -> mod 3 = 1 -> 2 base64 chars + '=='
const shortCanon = encodeShiftedExt(shortPlain, keyA);
assert.ok(shortCanon.endsWith('=='));
const b64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const lastDataIdx = b64Alphabet.indexOf(shortCanon[shortCanon.length - 3]);
const nonCanonChar = b64Alphabet[lastDataIdx ^ 1]; // flip unused LSB
const nonCanonExt = shortCanon.slice(0, -3) + nonCanonChar + '==';
assert.notEqual(Buffer.from(nonCanonExt, 'base64').toString('base64'), nonCanonExt);
assert.equal(t4Ext.decodeShiftedExt(nonCanonExt, keyA), shortPlain, 'decodeShiftedExt must not reject non-canonical base64 padding bits');

// 2. readFtyGuardArtifact retains native bytes even when compact ELF (< 0x191a5) makes deriveFtyNativeMask return null
const rodataPlain = Buffer.alloc(128, 0x00);
Buffer.from('RelocKey2026A', 'ascii').copy(rodataPlain, 40);
const compactPlainElf = buildCompactElfWithRodata(rodataPlain);
assert.equal(guardMod.deriveFtyNativeMask(compactPlainElf), null);

const appttPack = packShortTable(8, [
  { method: '<init>', value: 'okhttp/4.12.0', mask: 0x61 },
  { method: 'sign', value: 'GuangYingSignSecretKey_0123456789ABCD', mask: 0x62 }
]);
const appttDex = buildSyntheticDex([
  {
    name: 'Lcom/github/catvod/spider/AppTT;',
    shortValues: appttPack.values,
    methods: [
      { name: '<init>', xorCalls: appttPack.placements.filter(p => p.method === '<init>') },
      { name: 'sign', xorCalls: appttPack.placements.filter(p => p.method === 'sign') }
    ]
  }
]);

const compactPlainJar = wrapDexAsFtyGuardJar(appttDex, [{ name: 'assets/ftyguard_v8.so', data: compactPlainElf }]);
const artifactMeta = guardMod.readFtyGuardArtifact(compactPlainJar, false);
assert.ok(Buffer.isBuffer(artifactMeta.native) && artifactMeta.native.length === compactPlainElf.length, 'readFtyGuardArtifact must retain compact native .so');

// 3. Dynamic RC4 key scan in extractAppTT (plaintext relocated key in compact ELF .rodata + messy fty_0_0_ ext)
const appttPlainScanCfg = appttExt.extractAppTT(compactPlainJar, messyExt);
assert.equal(appttPlainScanCfg.origin, 'https://guangying.marco.test');
assert.equal(appttPlainScanCfg.api, 'https://guangying.marco.test/api.php/app');
assert.equal(appttPlainScanCfg.signKey, 'GuangYingSignSecretKey_0123456789ABCD');

// 4. Dynamic RC4 key scan with UNKNOWN XOR mask (0x3d) + trailing NUL^0x3d in compact ELF .rodata for BOTH extractAppTT and extractT4
const keyB = Buffer.from('MaskedKey9876', 'ascii');
assert.equal(keyB.length, 13);
const unknownMask = 0x3d;
const rodataMasked = Buffer.alloc(160, 0x00);
for (let i = 0; i < 13; i++) {
  rodataMasked[64 + i] = keyB[i] ^ unknownMask;
}
rodataMasked[64 + 13] = 0x00 ^ unknownMask; // XOR-masked NUL terminator
const compactMaskedElf = buildCompactElfWithRodata(rodataMasked);
const compactMaskedJar = wrapDexAsFtyGuardJar(appttDex, [{ name: 'assets/ftyguard_v8.so', data: compactMaskedElf }]);

const appttMaskedExt = 'fty_0_0_' + encodeShiftedExt('https://apptt-masked.marco.test/v1', keyB).replace(/=+$/, '');
const appttMaskedCfg = appttExt.extractAppTT(compactMaskedJar, appttMaskedExt);
assert.equal(appttMaskedCfg.origin, 'https://apptt-masked.marco.test');
assert.equal(appttMaskedCfg.api, 'https://apptt-masked.marco.test/v1');

const t4MaskedJson = JSON.stringify({ siteUrl: 'https://t4-masked.marco.test/api/vod', type: 4 });
const t4MaskedExt = 'fty_0_0_' + encodeShiftedExt(t4MaskedJson, keyB).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const t4MaskedCfg = t4Ext.extractT4(compactMaskedJar, t4MaskedExt);
assert.equal(t4MaskedCfg.origin, 'https://t4-masked.marco.test');
assert.equal(t4MaskedCfg.api, 'https://t4-masked.marco.test/api/vod');

// 5. Plaintext JSON / URL / plain Base64 fallback without any .so in extractAppTT and extractT4
const noSoJar = wrapDexAsFtyGuardJar(appttDex);
const plainB64AppTT = Buffer.from('https://b64-apptt.marco.test/api', 'utf8').toString('base64').replace(/=+$/, '');
const appttB64Cfg = appttExt.extractAppTT(noSoJar, plainB64AppTT);
assert.equal(appttB64Cfg.origin, 'https://b64-apptt.marco.test');
assert.equal(appttB64Cfg.api, 'https://b64-apptt.marco.test/api');

const plainB64T4 = Buffer.from(JSON.stringify({ siteUrl: 'https://b64-t4.marco.test/t4', type: 4 }), 'utf8').toString('base64').replace(/=+$/, '');
const t4B64Cfg = t4Ext.extractT4(noSoJar, plainB64T4);
assert.equal(t4B64Cfg.origin, 'https://b64-t4.marco.test');

console.log(JSON.stringify({
  ok: true,
  appttPlainApi: appttPlainScanCfg.api,
  appttMaskedApi: appttMaskedCfg.api,
  t4MaskedApi: t4MaskedCfg.api,
  appttB64Api: appttB64Cfg.api,
  t4B64Api: t4B64Cfg.api
}));
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["appttPlainApi"], "https://guangying.marco.test/api.php/app")
        self.assertEqual(res["appttMaskedApi"], "https://apptt-masked.marco.test/v1")
        self.assertEqual(res["t4MaskedApi"], "https://t4-masked.marco.test/api/vod")
        self.assertEqual(res["appttB64Api"], "https://b64-apptt.marco.test/api")
        self.assertEqual(res["t4B64Api"], "https://b64-t4.marco.test/t4")

    def test_14_catvodspiderios_start_default_config_companion_imageproxy_and_t4_aggregation(self) -> None:
        script = r"""
const http = require('node:http');
const os = require('node:os');
const { spawn } = require('node:child_process');

function httpReq(port, method, rawPath, bodyObj) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj !== undefined ? Buffer.from(JSON.stringify(bodyObj), 'utf8') : null;
    const headers = { host: `127.0.0.1:${port}` };
    if (payload) {
      headers['content-type'] = 'application/json; charset=utf-8';
      headers['content-length'] = String(payload.length);
    }
    const req = http.request({ host: '127.0.0.1', port, method, path: rawPath, headers }, res => {
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => resolve({
        status: res.statusCode,
        headers: res.headers,
        body: Buffer.concat(chunks).toString('utf8')
      }));
      res.on('error', reject);
    });
    req.setTimeout(15000, () => req.destroy(new Error('req_timeout')));
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

async function waitForReady(readyFile, timeoutMs = 10000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(readyFile)) {
      try {
        const data = JSON.parse(fs.readFileSync(readyFile, 'utf8'));
        if (data && data.port > 0 && typeof data.secret === 'string') return data;
      } catch (_) {}
    }
    await new Promise(r => setTimeout(r, 30));
  }
  throw new Error('host.cjs readyFile timeout');
}

(async () => {
  const runtimeRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'marco_catpaw_t14_'));
  const readyFile = path.join(runtimeRoot, 'ready.json');

  // CatVodSpiderios-style bundle: uses global.catServerFactory, NO catDartServerPort,
  // async function start(cfg = DEFAULT_CFG)
  const bundleSourceA = `'use strict';
const DEFAULT_CFG = {
  fromDefault: true,
  alist: ['default_alist_1'],
  customFlag: 'builtin_default'
};
let activeCfg = null;
let startArgCount = -1;
let startArgType = '';

async function start(cfg = DEFAULT_CFG) {
  startArgCount = arguments.length;
  startArgType = typeof arguments[0];
  activeCfg = cfg;
  const server = global.catServerFactory((req, res) => {
    const u = new URL('http://127.0.0.1' + req.url);
    if (req.method === 'GET' && u.pathname === '/t4') {
      res.writeHead(404, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: 'no_t4' }));
      return;
    }
    if (req.method === 'GET' && u.pathname === '/config') {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({
        video: {
          sites: [
            { key: 'nodejs_douban', name: 'Douban', api: '/spider/douban/0' },
            { key: 'vod_main', name: 'MainVod', api: '/spider/vod_main/0' },
            { key: 'nodejs_baseset', name: 'BaseSet', api: '/spider/baseset/0' },
            { key: 'non_spider', name: 'NonSpider', api: '/website' },
            { key: 'cfg_probe', name: 'CfgProbe', api: '/spider/cfg_probe/0', ext: { activeCfg, startArgCount, startArgType } }
          ]
        },
        pan: {
          sites: [
            { key: 'vod_main', name: 'MainVodDupInPan', api: '/spider/vod_main_dup/0' },
            { key: 'pan_quark', name: 'QuarkPan', api: '/spider/pan_quark/0' },
            { key: 'nodejs_mypan', name: 'MyPan', api: '/spider/mypan/0' }
          ]
        },
        music: {
          sites: [
            { key: 'music_lrc', name: 'LrcMusic', api: '/spider/music_lrc/0' },
            { name: 'KeylessFirst', api: '/spider/keyless/0' },
            { name: 'KeylessDup', api: '/spider/keyless/0' },
            { key: 'nodejs_gengxin', name: 'Gengxin', api: '/spider/gengxin/0' }
          ]
        }
      }));
      return;
    }
    if ((req.method === 'GET' || req.method === 'HEAD') && (u.pathname === '/imageProxy' || u.pathname.startsWith('/imageProxy/'))) {
      const target = u.searchParams.get('url') || u.pathname;
      res.writeHead(200, { 'Content-Type': 'image/jpeg', 'X-Image-Target': target });
      if (req.method === 'HEAD') { res.end(); return; }
      res.end(Buffer.from('FAKEJPEG:' + target));
      return;
    }
    if ((req.method === 'GET' || req.method === 'HEAD') && (u.pathname === '/lrcproxy' || u.pathname.startsWith('/lrcproxy/'))) {
      res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' });
      if (req.method === 'HEAD') { res.end(); return; }
      res.end('[00:01.00]Lyric:' + u.pathname);
      return;
    }
    if (req.method === 'POST' && u.pathname.startsWith('/spider/')) {
      const chunks = [];
      req.on('data', c => chunks.push(c));
      req.on('end', () => {
        if (u.pathname.endsWith('/init')) {
          res.writeHead(200, { 'Content-Type': 'application/json' });
          res.end(JSON.stringify({ ok: true }));
          return;
        }
        if (u.pathname.endsWith('/home')) {
          res.writeHead(200, { 'Content-Type': 'application/json' });
          res.end(JSON.stringify({
            spider: u.pathname,
            activeCfg,
            list: [{ vod_id: '1', vod_name: 'From:' + u.pathname }]
          }));
          return;
        }
        res.writeHead(404);
        res.end();
      });
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'not_found', path: u.pathname }));
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(3000, '0.0.0.0', resolve);
  });
}

module.exports = { start };
`;

  // Second bundle where both /t4 and /config return 404, exercising /full-config fallback + top-level sites
  const bundleSourceFullCfg = `'use strict';
async function start() {
  const server = global.catServerFactory((req, res) => {
    const u = new URL('http://127.0.0.1' + req.url);
    if (req.method === 'GET' && u.pathname === '/full-config') {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({
        video: { sites: [{ key: 'fc_video', name: 'FcVideo', api: '/spider/fc_video/0' }] },
        pan: { sites: [{ key: 'fc_pan', name: 'FcPan', api: '/spider/fc_pan/0' }, { key: 'nodejs_mypan', name: 'Skip', api: '/spider/mypan/0' }] },
        music: { sites: [{ key: 'fc_music', name: 'FcMusic', api: '/spider/fc_music/0' }] },
        sites: [
          { key: 'fc_pan', name: 'FcPanDup', api: '/spider/fc_pan_dup/0' },
          { key: 'fc_top', name: 'FcTop', api: '/spider/fc_top/0' }
        ]
      }));
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'not_found' }));
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(3001, '0.0.0.0', resolve);
  });
}
module.exports = { start };
`;

  const hashA = crypto.createHash('sha256').update(bundleSourceA, 'utf8').digest('hex');
  const dirA = path.join(runtimeRoot, hashA);
  fs.mkdirSync(dirA, { recursive: true });
  const scriptPathA = path.join(dirA, 'index.cjs');
  fs.writeFileSync(scriptPathA, bundleSourceA, 'utf8');

  const hashB = crypto.createHash('sha256').update(bundleSourceFullCfg, 'utf8').digest('hex');
  const dirB = path.join(runtimeRoot, hashB);
  fs.mkdirSync(dirB, { recursive: true });
  fs.writeFileSync(path.join(dirB, 'index.cjs'), bundleSourceFullCfg, 'utf8');

  const child = spawn(process.execPath, [path.join(catpawDir, 'host.cjs'), runtimeRoot, readyFile], {
    stdio: ['pipe', 'pipe', 'pipe']
  });
  child.stdout.resume();
  child.stderr.resume();

  try {
    const { port, secret } = await waitForReady(readyFile);
    const baseA = `/${secret}/${hashA}`;
    const publicBaseA = `http://127.0.0.1:${port}${baseA}`;

    // --- Test A: Without index.config.cjs ---
    const t4RespA = await httpReq(port, 'GET', `${baseA}/t4`);
    assert.equal(t4RespA.status, 200, `Expected 200 for /t4 fallback, got ${t4RespA.status}: ${t4RespA.body}`);
    const t4JsonA = JSON.parse(t4RespA.body);
    assert.ok(Array.isArray(t4JsonA.sites), 't4 response must include sites array');

    // Verify order (video -> pan -> music), dedup (key + keyless api), and admin key stripping
    const keysA = t4JsonA.sites.map(s => s.key || s.name);
    assert.deepEqual(
      keysA,
      ['nodejs_douban', 'vod_main', 'cfg_probe', 'pan_quark', 'music_lrc', 'KeylessFirst'],
      'Sites must preserve video->pan->music order, deduplicate key/api, and strip admin/non-spider entries'
    );

    const doubanSite = t4JsonA.sites.find(s => s.key === 'nodejs_douban');
    assert.equal(doubanSite.type, 4);
    assert.equal(doubanSite.searchable, 0);
    assert.equal(doubanSite.quickSearch, 0);
    assert.equal(doubanSite.api, `${publicBaseA}/api/spider/douban/0`);

    const vodMainSite = t4JsonA.sites.find(s => s.key === 'vod_main');
    assert.equal(vodMainSite.name, 'MainVod', 'First occurrence in video.sites must win over duplicate in pan.sites');
    assert.equal(vodMainSite.type, 4);
    assert.equal(vodMainSite.searchable, 1);
    assert.equal(vodMainSite.quickSearch, 1);
    assert.equal(vodMainSite.api, `${publicBaseA}/api/spider/vod_main/0`);

    const panSite = t4JsonA.sites.find(s => s.key === 'pan_quark');
    assert.equal(panSite.api, `${publicBaseA}/api/spider/pan_quark/0`);
    const musicSite = t4JsonA.sites.find(s => s.key === 'music_lrc');
    assert.equal(musicSite.api, `${publicBaseA}/api/spider/music_lrc/0`);

    // Verify bundle.start() was invoked with NO arguments (undefined), keeping DEFAULT_CFG intact
    const probeA = t4JsonA.sites.find(s => s.key === 'cfg_probe');
    assert.equal(probeA.ext.startArgCount, 0, 'bundle.start() without index.config.cjs must pass 0 arguments');
    assert.equal(probeA.ext.startArgType, 'undefined', 'bundle.start() first arg must be undefined, never {}');
    assert.deepEqual(probeA.ext.activeCfg, {
      fromDefault: true,
      alist: ['default_alist_1'],
      customFlag: 'builtin_default'
    });

    // Verify /imageProxy and /lrcproxy/ route whitelist + security guardrails
    const imgUrl = 'https://img1.doubanio.com/view/photo/l/public/p1.jpg';
    const imgGet = await httpReq(
      port,
      'GET',
      `${baseA}/imageProxy?url=${encodeURIComponent(imgUrl)}&headers=${encodeURIComponent('{}')}`
    );
    assert.equal(imgGet.status, 200, 'GET /imageProxy?url=... must be allowed');
    assert.equal(imgGet.body, `FAKEJPEG:${imgUrl}`);

    const imgHead = await httpReq(port, 'HEAD', `${baseA}/imageProxy?url=${encodeURIComponent(imgUrl)}`);
    assert.equal(imgHead.status, 200, 'HEAD /imageProxy?url=... must be allowed');

    const imgSub = await httpReq(port, 'GET', `${baseA}/imageProxy/thumb/p1.jpg`);
    assert.equal(imgSub.status, 200, 'GET /imageProxy/... subpath must be allowed');

    const lrcGet = await httpReq(port, 'GET', `${baseA}/lrcproxy/song1`);
    assert.equal(lrcGet.status, 200, 'GET /lrcproxy/song1 must be allowed');
    assert.equal(lrcGet.body, '[00:01.00]Lyric:/lrcproxy/song1');

    const lrcHead = await httpReq(port, 'HEAD', `${baseA}/lrcproxy/song1`);
    assert.equal(lrcHead.status, 200, 'HEAD /lrcproxy/song1 must be allowed');

    const lrcExact = await httpReq(port, 'GET', `${baseA}/lrcproxy`);
    assert.equal(lrcExact.status, 200, 'GET /lrcproxy exact path must be allowed');

    // Blocked methods & paths must return 403
    const imgPost = await httpReq(port, 'POST', `${baseA}/imageProxy`, { url: imgUrl });
    assert.equal(imgPost.status, 403, 'POST /imageProxy must be blocked with 403');

    const lrcPost = await httpReq(port, 'POST', `${baseA}/lrcproxy/song1`, {});
    assert.equal(lrcPost.status, 403, 'POST /lrcproxy/song1 must be blocked with 403');

    const traversalRoot = await httpReq(port, 'GET', `${baseA}/../etc/passwd`);
    assert.equal(traversalRoot.status, 403, 'GET /../etc/passwd must be blocked with 403');

    const traversalImg = await httpReq(port, 'GET', `${baseA}/imageProxy/../config`);
    assert.equal(traversalImg.status, 403, 'GET /imageProxy/../config must be blocked with 403');

    const traversalLrc = await httpReq(port, 'GET', `${baseA}/lrcproxy/%2e%2e/config`);
    assert.equal(traversalLrc.status, 403, 'GET /lrcproxy/%2e%2e/config must be blocked with 403');

    const adminCfg = await httpReq(port, 'GET', `${baseA}/config`);
    assert.equal(adminCfg.status, 403, 'Direct GET /config admin route must remain blocked with 403');

    // Direct endpoint fallback site lookup across pan.sites and music.sites
    const directPan = await httpReq(port, 'POST', `${baseA}/home`, { site: { key: 'pan_quark' } });
    assert.equal(directPan.status, 200);
    assert.equal(JSON.parse(directPan.body).spider, '/spider/pan_quark/0/home');

    const directMusic = await httpReq(port, 'POST', `${baseA}/home`, { site: { key: 'paw_music_lrc' } });
    assert.equal(directMusic.status, 200);
    assert.equal(JSON.parse(directMusic.body).spider, '/spider/music_lrc/0/home');

    // --- Test B: Companion index.config.cjs with default export (index.cjs SHA-256 untouched) ---
    const rel1 = await httpReq(port, 'POST', `${baseA}/_release`);
    assert.equal(rel1.status, 200);

    const companionPathA = path.join(dirA, 'index.config.cjs');
    fs.writeFileSync(
      companionPathA,
      "module.exports = { default: { customFlag: 'from_companion' } };\n",
      'utf8'
    );
    // Assert index.cjs SHA-256 was not modified at all
    const shaAfterCompanion = crypto.createHash('sha256').update(fs.readFileSync(scriptPathA)).digest('hex');
    assert.equal(shaAfterCompanion, hashA, 'index.cjs SHA-256 must remain 100% untouched');

    const t4RespB = await httpReq(port, 'GET', `${baseA}/t4`);
    assert.equal(t4RespB.status, 200, `Expected 200 with companion config, got ${t4RespB.status}: ${t4RespB.body}`);
    const probeB = JSON.parse(t4RespB.body).sites.find(s => s.key === 'cfg_probe');
    assert.equal(probeB.ext.startArgCount, 1);
    assert.deepEqual(probeB.ext.activeCfg, { customFlag: 'from_companion' });

    // Also verify plain CommonJS object export (no .default wrapper) in index.config.cjs
    const rel2 = await httpReq(port, 'POST', `${baseA}/_release`);
    assert.equal(rel2.status, 200);
    fs.writeFileSync(
      companionPathA,
      "module.exports = { customFlag: 'from_plain_cjs' };\n",
      'utf8'
    );
    const t4RespPlain = await httpReq(port, 'GET', `${baseA}/t4`);
    assert.equal(t4RespPlain.status, 200);
    const probePlain = JSON.parse(t4RespPlain.body).sites.find(s => s.key === 'cfg_probe');
    assert.deepEqual(probePlain.ext.activeCfg, { customFlag: 'from_plain_cjs' });

    // --- Test C: /full-config fallback + top-level sites aggregation ---
    const baseB = `/${secret}/${hashB}`;
    const t4RespFull = await httpReq(port, 'GET', `${baseB}/t4`);
    assert.equal(t4RespFull.status, 200);
    const fullKeys = JSON.parse(t4RespFull.body).sites.map(s => s.key);
    assert.deepEqual(fullKeys, ['fc_video', 'fc_pan', 'fc_music', 'fc_top']);

    console.log(JSON.stringify({
      ok: true,
      testASites: keysA,
      testBFlag: probeB.ext.activeCfg.customFlag,
      testCKeys: fullKeys
    }));
  } finally {
    try { child.stdin.end(); } catch (_) {}
    try { child.kill('SIGTERM'); } catch (_) {}
    await new Promise(resolve => {
      const t = setTimeout(() => {
        try { child.kill('SIGKILL'); } catch (_) {}
        resolve();
      }, 2000);
      child.once('exit', () => { clearTimeout(t); resolve(); });
    });
    fs.rmSync(runtimeRoot, { recursive: true, force: true });
  }
})().catch(err => {
  console.error(err);
  process.exit(1);
});
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(
            res["testASites"],
            ["nodejs_douban", "vod_main", "cfg_probe", "pan_quark", "music_lrc", "KeylessFirst"],
        )
        self.assertEqual(res["testBFlag"], "from_companion")
        self.assertEqual(res["testCKeys"], ["fc_video", "fc_pan", "fc_music", "fc_top"])

    def test_15_dual_mode_cat_server_factory_without_default_cfg_and_catvodspiderios_default_cfg(self) -> None:
        script = r"""
const http = require('node:http');
const os = require('node:os');
const { spawn } = require('node:child_process');

function httpReq(port, method, reqPath, bodyObj) {
  return new Promise((resolve, reject) => {
    const payload = bodyObj !== undefined ? Buffer.from(JSON.stringify(bodyObj), 'utf8') : null;
    const req = http.request({
      hostname: '127.0.0.1',
      port,
      path: reqPath,
      method,
      headers: payload ? { 'Content-Type': 'application/json', 'Content-Length': payload.length } : {}
    }, res => {
      const chunks = [];
      res.on('data', c => chunks.push(c));
      res.on('end', () => resolve({
        status: res.statusCode,
        headers: res.headers,
        body: Buffer.concat(chunks).toString('utf8')
      }));
    });
    req.on('error', reject);
    if (payload) req.write(payload);
    req.end();
  });
}

async function waitForReady(readyFile, timeoutMs = 8000) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(readyFile)) {
      try {
        const data = JSON.parse(fs.readFileSync(readyFile, 'utf8'));
        if (data && data.port && data.secret) return data;
      } catch (_) {}
    }
    await new Promise(r => setTimeout(r, 40));
  }
  throw new Error('ready.json timed out');
}

(async () => {
  const runtimeRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'marco-dual-start-'));
  const readyFile = path.join(runtimeRoot, 'ready.json');

  // Bundle 1: catServerFactory bundle whose start(cfg) throws TypeError when cfg === undefined
  const bundleCatFactoryStrictCfg = `'use strict';
let callHistory = [];
async function start(cfg) {
  callHistory.push({ argCount: arguments.length, argType: typeof arguments[0] });
  // Deliberately dereference cfg without default parameter (throws TypeError when cfg is undefined)
  const keys = Object.keys(cfg);
  const server = global.catServerFactory((req, res) => {
    const u = new URL('http://127.0.0.1' + req.url);
    if (req.method === 'GET' && u.pathname === '/t4') {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({
        sites: [
          {
            key: 'strict_cfg_site',
            name: 'StrictCfgSite',
            type: 4,
            api: '/api/spider/strict/0',
            ext: { callHistory, cfgKeys: keys }
          }
        ]
      }));
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'not_found' }));
  });
  await new Promise((resolve, reject) => {
    server.once('error', reject);
    server.listen(3000, '0.0.0.0', resolve);
  });
}
module.exports = { start };
`;

  // Bundle 2: CatVodSpiderios bundle with start(cfg = DEFAULT_CFG) calling server.listen() synchronously without awaiting
  const bundleCatVodDefaultCfg = `'use strict';
const DEFAULT_CFG = { mode: 'catvod_default', providers: ['quark', 'uc'] };
let capturedArgs = -1;
let capturedType = '';
let capturedCfg = null;
async function start(cfg = DEFAULT_CFG) {
  capturedArgs = arguments.length;
  capturedType = typeof arguments[0];
  capturedCfg = cfg;
  const server = global.catServerFactory((req, res) => {
    const u = new URL('http://127.0.0.1' + req.url);
    if (req.method === 'GET' && u.pathname === '/config') {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify({
        video: {
          sites: [
            {
              key: 'catvod_default_site',
              name: 'CatVodDefault',
              api: '/spider/catvod_default/0',
              ext: { capturedArgs, capturedType, capturedCfg }
            }
          ]
        }
      }));
      return;
    }
    res.writeHead(404, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ error: 'not_found' }));
  });
  // Deliberately return before 'listening' fires to verify host.cjs waits up to 200ms before fallback
  server.listen(3001, '0.0.0.0');
}
module.exports = { start };
`;

  const hashStrict = crypto.createHash('sha256').update(bundleCatFactoryStrictCfg, 'utf8').digest('hex');
  const dirStrict = path.join(runtimeRoot, hashStrict);
  fs.mkdirSync(dirStrict, { recursive: true });
  fs.writeFileSync(path.join(dirStrict, 'index.cjs'), bundleCatFactoryStrictCfg, 'utf8');

  const hashDefault = crypto.createHash('sha256').update(bundleCatVodDefaultCfg, 'utf8').digest('hex');
  const dirDefault = path.join(runtimeRoot, hashDefault);
  fs.mkdirSync(dirDefault, { recursive: true });
  fs.writeFileSync(path.join(dirDefault, 'index.cjs'), bundleCatVodDefaultCfg, 'utf8');

  const child = spawn(process.execPath, [path.join(catpawDir, 'host.cjs'), runtimeRoot, readyFile], {
    stdio: ['pipe', 'pipe', 'pipe']
  });
  child.stdout.resume();
  child.stderr.resume();

  try {
    const { port, secret } = await waitForReady(readyFile);

    // 1. Strict cfg bundle must recover via automatic bundle.start({}) fallback and serve /t4
    const respStrict = await httpReq(port, 'GET', `/${secret}/${hashStrict}/t4`);
    assert.equal(respStrict.status, 200, `Expected 200 for strict cfg bundle, got ${respStrict.status}: ${respStrict.body}`);
    const jsonStrict = JSON.parse(respStrict.body);
    assert.equal(jsonStrict.sites.length, 1);
    assert.equal(jsonStrict.sites[0].key, 'strict_cfg_site');
    assert.deepEqual(jsonStrict.sites[0].ext.callHistory, [
      { argCount: 0, argType: 'undefined' },
      { argCount: 1, argType: 'object' }
    ]);

    // 2. CatVodSpiderios default cfg bundle (even without awaiting listen) must preserve 0-arg undefined + DEFAULT_CFG
    const respDefault = await httpReq(port, 'GET', `/${secret}/${hashDefault}/t4`);
    assert.equal(respDefault.status, 200, `Expected 200 for CatVodSpiderios default cfg bundle, got ${respDefault.status}: ${respDefault.body}`);
    const jsonDefault = JSON.parse(respDefault.body);
    assert.equal(jsonDefault.sites.length, 1);
    assert.equal(jsonDefault.sites[0].key, 'catvod_default_site');
    assert.equal(jsonDefault.sites[0].ext.capturedArgs, 0);
    assert.equal(jsonDefault.sites[0].ext.capturedType, 'undefined');
    assert.deepEqual(jsonDefault.sites[0].ext.capturedCfg, {
      mode: 'catvod_default',
      providers: ['quark', 'uc']
    });

    console.log(JSON.stringify({
      ok: true,
      strictCallCount: jsonStrict.sites[0].ext.callHistory.length,
      defaultArgs: jsonDefault.sites[0].ext.capturedArgs,
      defaultMode: jsonDefault.sites[0].ext.capturedCfg.mode
    }));
  } finally {
    try { child.stdin.end(); } catch (_) {}
    try { child.kill('SIGTERM'); } catch (_) {}
    await new Promise(resolve => {
      const t = setTimeout(() => {
        try { child.kill('SIGKILL'); } catch (_) {}
        resolve();
      }, 2000);
      child.once('exit', () => { clearTimeout(t); resolve(); });
    });
    fs.rmSync(runtimeRoot, { recursive: true, force: true });
  }
})().catch(err => {
  console.error(err);
  process.exit(1);
});
"""
        res = self._run_node(script)
        self.assertTrue(res["ok"])
        self.assertEqual(res["strictCallCount"], 2)
        self.assertEqual(res["defaultArgs"], 0)
        self.assertEqual(res["defaultMode"], "catvod_default")


if __name__ == "__main__":
    unittest.main()
