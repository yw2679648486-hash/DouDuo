// 选档不能选到 format=dash（只有画面没有声音）。
const fs = require('fs'), path = require('path'), assert = require('assert');
const s = fs.readFileSync(path.join(__dirname, '..', 'DouDuo', 'DouyinFeedView.swift'), 'utf8');
const cut = (from, to) => { const i = s.indexOf(from); assert(i > 0, from); return s.slice(i, s.indexOf(to, i)); };
const unesc = t => t.replace(/\\\\/g, '\\');
eval(unesc(cut('const pickPlay = l =>', 'const mapA = a =>')).replace(/const (\w+) =/g, 'var $1 ='));
const g = (n, br, fmt, h265) => ({ gear_name: n, bit_rate: br, format: fmt, is_h265: h265 ? 1 : 0, play_addr: { url_list: ['https://v/' + n + '/' + fmt] } });
const v = { bit_rate: [
  g('normal_1080_0', 887632, 'mp4'), g('normal_1080_0', 825611, 'dash'), g('normal_540_0', 767142, 'mp4'),
  g('low_540_0', 575350, 'mp4'), g('adapt_low_540_0', 417319, 'mp4'), g('adapt_low_540_0', 355326, 'dash'),
  g('540_2_1', 277465, 'mp4', 1), g('540_2_1', 225025, 'dash', 1), g('540_3_1', 188243, 'mp4', 1), g('540_3_1', 150000, 'dash', 1),
] };
for (const [name, pick] of [['bestRate', bestRate], ['fastRate', fastRate], ['saverRate', saverRate]]) {
  const r = pick(v); assert(r, name); assert.strictEqual(r.format, 'mp4', name + ' picked ' + r.gear_name + ' ' + r.format);
}
assert.strictEqual(saverRate(v).gear_name, '540_3_1', '省流量档 = 带声音里码率最低的 ≥540p');
// 老数据没有 format 字段：照常可选
assert(saverRate({ bit_rate: [{ gear_name: '540_2_1', bit_rate: 1, play_addr: { url_list: ['x'] } }] }));
const gs = gearList(v);
assert.deepStrictEqual(gs.map(x => x.res), [1080, 540], '每个分辨率一档，高到低');
assert.strictEqual(gs[0].url, 'https://v/normal_1080_0/mp4', '1080 选带声音的 mp4');
assert.strictEqual(gs[1].url, 'https://v/normal_540_0/mp4', '540 选有效码率最高的一档');
// 每档分别给出 H.264 / H.265 的地址，供「解码格式」挑
assert.strictEqual(gs[0].avc, 'https://v/normal_1080_0/mp4'); assert(!('hevc' in gs[0]), '没有就不给');
assert.strictEqual(gs[1].avc, 'https://v/normal_540_0/mp4'); assert.strictEqual(gs[1].hevc, 'https://v/540_2_1/mp4');
// 手机端：档位表里只有 H.265，H.264 单独给
const phone = gearList({ bit_rate: [Object.assign(g('720_1_1', 9e5, 'mp4', 1), { play_addr: { width: 720, height: 1280, url_list: ['h720'] } }),
  Object.assign(g('540_1_1', 6e5, 'mp4', 1), { play_addr: { width: 576, height: 1024, url_list: ['h576'] } })], play_addr_h264: { width: 576, height: 1024, url_list: ['c576'] } });
assert.deepStrictEqual(phone, [{ res: 720, url: 'h720', hevc: 'h720' }, { res: 576, url: 'h576', avc: 'c576', hevc: 'h576' }]);
console.log('ok gear audio');
