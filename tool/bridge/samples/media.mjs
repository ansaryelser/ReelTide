// Set --config to a text file containing one authorized HTTP(S) video URL.
let media;
export function init(value) { media = value.trim(); }
export function home() {
  return { class: [{ type_id: '1', type_name: '短片' }], list: [{ vod_id: 'demo', vod_name: '配对示例' }] };
}
export const category = home;
export const search = home;
export function detail(id) {
  return { list: [{ vod_id: id, vod_name: '配对示例', vod_play_from: '示例', vod_play_url: '正片$sample' }] };
}
export function play() { return { parse: 0, url: media || 'https://example.invalid/sample.mp4' }; }
