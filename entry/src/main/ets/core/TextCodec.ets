// Pure ArkTS/TS hashing and text helpers. No platform imports: shared by the app and Node unit tests.

export function utf8Bytes(input: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < input.length; i++) {
    let code: number = input.charCodeAt(i);
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < input.length) {
      const next: number = input.charCodeAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        code = 0x10000 + ((code - 0xD800) << 10) + (next - 0xDC00);
        i++;
      }
    }
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xC0 | (code >> 6));
      out.push(0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
      out.push(0xE0 | (code >> 12));
      out.push(0x80 | ((code >> 6) & 0x3F));
      out.push(0x80 | (code & 0x3F));
    } else {
      out.push(0xF0 | (code >> 18));
      out.push(0x80 | ((code >> 12) & 0x3F));
      out.push(0x80 | ((code >> 6) & 0x3F));
      out.push(0x80 | (code & 0x3F));
    }
  }
  return out;
}

function toHex(bytes: number[]): string {
  let s: string = '';
  for (let i = 0; i < bytes.length; i++) {
    const h: string = (bytes[i] & 0xFF).toString(16);
    s += h.length === 1 ? '0' + h : h;
  }
  return s;
}

function rotl32(x: number, c: number): number {
  return ((x << c) | (x >>> (32 - c))) >>> 0;
}

const MD5_S: number[] = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
];

const MD5_K: number[] = [
  0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
  0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
  0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
  0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
  0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
  0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
  0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
  0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
];

export function md5Hex(input: string): string {
  const bytes: number[] = utf8Bytes(input);
  const msgLen: number = bytes.length;
  const total: number = (((msgLen + 8) >> 6) + 1) << 6;
  const data: number[] = new Array<number>(total).fill(0);
  for (let i = 0; i < msgLen; i++) {
    data[i] = bytes[i];
  }
  data[msgLen] = 0x80;
  data[total - 8] = (msgLen << 3) & 0xFF;
  data[total - 7] = (msgLen >>> 5) & 0xFF;
  data[total - 6] = (msgLen >>> 13) & 0xFF;
  data[total - 5] = (msgLen >>> 21) & 0xFF;
  data[total - 4] = 0;
  data[total - 3] = 0;
  data[total - 2] = 0;
  data[total - 1] = 0;

  let a0: number = 0x67452301;
  let b0: number = 0xefcdab89;
  let c0: number = 0x98badcfe;
  let d0: number = 0x10325476;

  for (let chunk = 0; chunk < total; chunk += 64) {
    const M: number[] = new Array<number>(16).fill(0);
    for (let j = 0; j < 16; j++) {
      const k: number = chunk + j * 4;
      M[j] = ((data[k] | (data[k + 1] << 8) | (data[k + 2] << 16) | (data[k + 3] << 24)) >>> 0);
    }
    let A: number = a0;
    let B: number = b0;
    let C: number = c0;
    let D: number = d0;
    for (let i = 0; i < 64; i++) {
      let F: number = 0;
      let g: number = 0;
      if (i < 16) {
        F = (B & C) | ((~B) & D);
        g = i;
      } else if (i < 32) {
        F = (D & B) | ((~D) & C);
        g = (5 * i + 1) % 16;
      } else if (i < 48) {
        F = B ^ C ^ D;
        g = (3 * i + 5) % 16;
      } else {
        F = C ^ (B | (~D));
        g = (7 * i) % 16;
      }
      const sum: number = (A + F + MD5_K[i] + M[g]) >>> 0;
      const rotated: number = (rotl32(sum, MD5_S[i]) + B) >>> 0;
      A = D;
      D = C;
      C = B;
      B = rotated;
    }
    a0 = (a0 + A) >>> 0;
    b0 = (b0 + B) >>> 0;
    c0 = (c0 + C) >>> 0;
    d0 = (d0 + D) >>> 0;
  }

  const digest: number[] = [];
  const words: number[] = [a0, b0, c0, d0];
  for (let i = 0; i < 4; i++) {
    digest.push(words[i] & 0xFF);
    digest.push((words[i] >>> 8) & 0xFF);
    digest.push((words[i] >>> 16) & 0xFF);
    digest.push((words[i] >>> 24) & 0xFF);
  }
  return toHex(digest);
}

const SHA256_K: number[] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];

function rotr32(x: number, c: number): number {
  return ((x >>> c) | (x << (32 - c))) >>> 0;
}

export function sha256Hex(input: string): string {
  const bytes: number[] = utf8Bytes(input);
  const msgLen: number = bytes.length;
  const total: number = (((msgLen + 8) >> 6) + 1) << 6;
  const data: number[] = new Array<number>(total).fill(0);
  for (let i = 0; i < msgLen; i++) {
    data[i] = bytes[i];
  }
  data[msgLen] = 0x80;
  const bitLen: number = msgLen * 8;
  const hi: number = Math.floor(bitLen / 4294967296);
  const lo: number = bitLen >>> 0;
  data[total - 8] = (hi >>> 24) & 0xFF;
  data[total - 7] = (hi >>> 16) & 0xFF;
  data[total - 6] = (hi >>> 8) & 0xFF;
  data[total - 5] = hi & 0xFF;
  data[total - 4] = (lo >>> 24) & 0xFF;
  data[total - 3] = (lo >>> 16) & 0xFF;
  data[total - 2] = (lo >>> 8) & 0xFF;
  data[total - 1] = lo & 0xFF;

  const H: number[] = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
  ];

  for (let chunk = 0; chunk < total; chunk += 64) {
    const W: number[] = new Array<number>(64).fill(0);
    for (let i = 0; i < 16; i++) {
      const k: number = chunk + i * 4;
      W[i] = ((data[k] << 24) | (data[k + 1] << 16) | (data[k + 2] << 8) | data[k + 3]) >>> 0;
    }
    for (let i = 16; i < 64; i++) {
      const s0: number = rotr32(W[i - 15], 7) ^ rotr32(W[i - 15], 18) ^ (W[i - 15] >>> 3);
      const s1: number = rotr32(W[i - 2], 17) ^ rotr32(W[i - 2], 19) ^ (W[i - 2] >>> 10);
      W[i] = (W[i - 16] + s0 + W[i - 7] + s1) >>> 0;
    }
    let a: number = H[0];
    let b: number = H[1];
    let c: number = H[2];
    let d: number = H[3];
    let e: number = H[4];
    let f: number = H[5];
    let g: number = H[6];
    let h: number = H[7];
    for (let i = 0; i < 64; i++) {
      const S1: number = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
      const ch: number = (e & f) ^ ((~e) & g);
      const temp1: number = (h + S1 + ch + SHA256_K[i] + W[i]) >>> 0;
      const S0: number = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
      const maj: number = (a & b) ^ (a & c) ^ (b & c);
      const temp2: number = (S0 + maj) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }
    H[0] = (H[0] + a) >>> 0;
    H[1] = (H[1] + b) >>> 0;
    H[2] = (H[2] + c) >>> 0;
    H[3] = (H[3] + d) >>> 0;
    H[4] = (H[4] + e) >>> 0;
    H[5] = (H[5] + f) >>> 0;
    H[6] = (H[6] + g) >>> 0;
    H[7] = (H[7] + h) >>> 0;
  }

  const digest: number[] = [];
  for (let i = 0; i < 8; i++) {
    digest.push((H[i] >>> 24) & 0xFF);
    digest.push((H[i] >>> 16) & 0xFF);
    digest.push((H[i] >>> 8) & 0xFF);
    digest.push(H[i] & 0xFF);
  }
  return toHex(digest);
}

export function hexOfString(input: string): string {
  return toHex(utf8Bytes(input));
}

export function randomSalt(length: number): string {
  const chars: string = 'abcdefghijklmnopqrstuvwxyz0123456789';
  let s: string = '';
  for (let i = 0; i < length; i++) {
    s += chars.charAt(Math.floor(Math.random() * chars.length));
  }
  return s;
}

// Sorted raw key=value pairs (no URL encoding), matching fnOS authx signing rules.
export function sortedQueryForSign(pairs: Record<string, string>): string {
  const keys: string[] = Object.keys(pairs).sort();
  const parts: string[] = [];
  for (let i = 0; i < keys.length; i++) {
    parts.push(keys[i] + '=' + pairs[keys[i]]);
  }
  return parts.join('&');
}

export function buildTemplateUrl(template: string, values: Record<string, string>): string {
  let url: string = template;
  const keys: string[] = Object.keys(values);
  for (let i = 0; i < keys.length; i++) {
    const token: string = '{' + keys[i] + '}';
    url = url.split(token).join(encodeURIComponent(values[keys[i]]));
  }
  return url;
}

export function stripTrailingSlash(url: string): string {
  let u: string = url.trim();
  while (u.length > 0 && u.charAt(u.length - 1) === '/') {
    u = u.substring(0, u.length - 1);
  }
  return u;
}

export function safeDecode(s: string): string {
  try {
    return decodeURIComponent(s);
  } catch (e) {
    return s;
  }
}

export function baseName(path: string): string {
  let p: string = path;
  const hash: number = p.indexOf('#');
  if (hash >= 0) { p = p.substring(0, hash); }
  const q: number = p.indexOf('?');
  if (q >= 0) { p = p.substring(0, q); }
  const slash: number = p.lastIndexOf('/');
  if (slash >= 0) { p = p.substring(slash + 1); }
  return safeDecode(p);
}
