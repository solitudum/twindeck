import json
import re
import sys

from requests import Session
from ytmusicapi import YTMusic


class BoundedSession(Session):
    def request(self, *args, **kwargs):
        kwargs.setdefault("timeout", 20)
        return super().request(*args, **kwargs)


def search(query):
    client = YTMusic(requests_session=BoundedSession())
    rows = client.search(query, filter="songs", limit=12)
    results = []
    seen = set()
    for row in rows:
        video_id = row.get("videoId")
        if not video_id or video_id in seen or not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
            continue
        seen.add(video_id)
        artists = [
            artist["name"] for artist in row.get("artists", []) if artist.get("name")
        ]
        results.append(
            {
                "id": video_id,
                "title": row.get("title") or "Untitled",
                "artist": ", ".join(artists),
                "album": (row.get("album") or {}).get("name", ""),
                "duration": row.get("duration") or "",
            }
        )
    return results[:12]


if __name__ == "__main__":
    print(json.dumps(search(sys.argv[1]), ensure_ascii=False))
