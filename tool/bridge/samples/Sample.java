import java.util.*;

public class Sample {
    public String homeContent(boolean filters) {
        return "{\"class\":[{\"type_id\":\"1\",\"type_name\":\"Short\"}],"
            + "\"list\":[{\"vod_id\":\"demo\",\"vod_name\":\"Example\"}]}";
    }
    public String categoryContent(String id, String page, boolean filters, Map<String,String> extra) {
        return homeContent(false);
    }
    public String searchContent(String keyword, boolean quick) { return homeContent(false); }
    public String detailContent(List<String> ids) {
        return "{\"list\":[{\"vod_id\":\"demo\",\"vod_name\":\"Example\","
            + "\"vod_play_from\":\"Sample\",\"vod_play_url\":\"HD$sample\"}]}";
    }
    public String playerContent(String flag, String id, List<String> flags) {
        return "{\"parse\":0,\"url\":\"https://example.invalid/sample.mp4\"}";
    }
}
