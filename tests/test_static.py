import re


def test_static_urls_are_versioned(client):
    html = client.get("/").text
    urls = re.findall(r'(?:href|src)="(/static/[^"]+)"', html)
    assert len(urls) == 5
    for url in urls:
        assert re.fullmatch(r"/static/[\w.-]+\?v=[0-9a-f]{10}", url)
        assert client.get(url).status_code == 200
