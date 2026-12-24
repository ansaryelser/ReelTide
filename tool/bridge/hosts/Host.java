import java.io.*;
import java.lang.reflect.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

// Source-file launcher for PC-compatible, self-contained providers. No Android SDK.
class Host {
    static String next(BufferedReader input) throws IOException {
        return new String(Base64.getDecoder().decode(input.readLine()), StandardCharsets.UTF_8);
    }

    static Object call(Object instance, String name, Object... values) throws Exception {
        for (Method m : instance.getClass().getMethods()) {
            if (!m.getName().equals(name) || m.getParameterCount() != values.length) continue;
            try { return m.invoke(instance, values); }
            catch (IllegalArgumentException mismatch) { /* Try a compatible overload. */ }
        }
        throw new NoSuchMethodException(name);
    }

    public static void main(String[] args) throws Exception {
        PrintStream output = System.out;
        System.setOut(System.err);
        BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
        String method = next(input), id = next(input), keyword = next(input), flag = next(input);
        String page = next(input), config = next(input), json = next(input);
        Object service = Class.forName(args[0]).getDeclaredConstructor().newInstance();
        Object result;
        try {
            result = call(service, "handle", method, json, config);
        } catch (NoSuchMethodException unused) {
            try { call(service, "init", config); }
            catch (NoSuchMethodException optional) {
                try { call(service, "init", null, config); }
                catch (NoSuchMethodException ignored) { /* Stateless providers need no init. */ }
            }
            result = switch (method) {
                case "home" -> call(service, "homeContent", true);
                case "category" -> call(service, "categoryContent", id, page, true, new HashMap<String,String>());
                case "search" -> {
                    try { yield call(service, "searchContent", keyword, false, page); }
                    catch (NoSuchMethodException fallback) { yield call(service, "searchContent", keyword, false); }
                }
                case "detail" -> call(service, "detailContent", new ArrayList<>(List.of(id)));
                case "play" -> call(service, "playerContent", flag, id, new ArrayList<String>());
                default -> throw new IllegalArgumentException();
            };
        }
        if (!(result instanceof String)) throw new IllegalArgumentException("Expected JSON string");
        output.write(result.toString().getBytes(StandardCharsets.UTF_8));
        output.flush();
    }
}
