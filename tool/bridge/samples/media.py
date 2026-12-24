class Spider:
    def init(self, config):
        self.url = config.strip() or "https://example.invalid/sample.mp4"

    def homeContent(self, filters):
        return {"class": [{"type_id": "1", "type_name": "短片"}],
                "list": [{"vod_id": "demo", "vod_name": "配对示例"}]}

    def categoryContent(self, category, page, filters, extra):
        return self.homeContent(False)

    def searchContent(self, keyword, quick, page=1):
        return self.homeContent(False)

    def detailContent(self, ids):
        return {"list": [{"vod_id": ids[0], "vod_name": "配对示例",
                          "vod_play_from": "示例", "vod_play_url": "正片$sample"}]}

    def playerContent(self, flag, media, flags):
        return {"parse": 0, "url": self.url}
