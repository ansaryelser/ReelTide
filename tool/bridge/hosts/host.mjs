// Only the server operator selects the module. No remote paths or source text.
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const { method, params: p, config } = JSON.parse(readFileSync(0, 'utf8'));
const write = process.stdout.write.bind(process.stdout);
console.log = console.info = console.debug = () => {};
const module = await import(pathToFileURL(process.argv[2]).href);
const handler = module.default ?? module;
const page = p.page ?? 1;

async function dispatch() {
  if (typeof handler.handle === 'function') return handler.handle(method, p, config);
  if (typeof handler.init === 'function') await handler.init(config);
  switch (method) {
    case 'home': {
      const value = await handler.home(true);
      if (p.categories || !handler.homeVod) return value;
      const result = typeof value === 'string' ? JSON.parse(value) : value;
      if (!result.list?.length) {
        const more = await handler.homeVod();
        return { ...result, list: (typeof more === 'string' ? JSON.parse(more) : more).list ?? [] };
      }
      return result;
    }
    case 'category': return handler.category(p.id, page, true, {});
    case 'search': return handler.search(p.keyword, false, page);
    case 'detail': return handler.detail(p.id);
    case 'play': return handler.play(p.flag, p.id, []);
    default: throw Error('Unknown method');
  }
}
const result = await dispatch();
write(typeof result === 'string' ? result : JSON.stringify(result));
