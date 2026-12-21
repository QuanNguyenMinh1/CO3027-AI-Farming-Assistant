import json
import logging
import re
import threading
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional
from urllib.parse import urljoin, urlparse

import requests
from bs4 import BeautifulSoup
from sqlalchemy.orm import Session

from app.database import SessionLocal
from app.models import MaterialItemModel

logger = logging.getLogger(__name__)

VN_TZ = timezone(timedelta(hours=7))
REQUEST_TIMEOUT = 15
CRAWL_DELAY_SEC = 0.4
_CRAWL_LOCK = threading.Lock()

HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        "AppleWebKit/537.36 (KHTML, like Gecko) "
        "Chrome/130.0.0.0 Safari/537.36 NongTroBot/1.0"
    ),
    "Accept-Language": "vi-VN,vi;q=0.9,en;q=0.8",
}

LEGACY_MOCK_URLS = {
    "https://binhdien.com",
    "https://binhdien.com/san-pham/dau-trau-20-20-15-te",
    "https://dpm.vn/san-pham/npk-phu-my-16-16-8",
    "https://songgianh.com.vn/phan-huu-co-vi-sinh",
}

SOURCES: List[Dict[str, Any]] = [
    {
        "key": "nnp_npk",
        "type": "store_collection",
        "source_name": "Nông Nghiệp Phố",
        "category": "Phân bón NPK",
        "url": "https://nongnghieppho.vn/collections/phan-npk",
        "limit": 10,
    },
    {
        "key": "nnp_organic",
        "type": "store_collection",
        "source_name": "Nông Nghiệp Phố",
        "category": "Phân hữu cơ",
        "url": "https://nongnghieppho.vn/collections/phan-huu-co",
        "limit": 10,
    },
    {
        "key": "nnp_trichoderma",
        "type": "store_collection",
        "source_name": "Nông Nghiệp Phố",
        "category": "Chế phẩm sinh học",
        "url": "https://nongnghieppho.vn/collections/nam-trichoderma",
        "limit": 6,
    },
    {
        "key": "nnp_visinh",
        "type": "store_collection",
        "source_name": "Nông Nghiệp Phố",
        "category": "Chế phẩm sinh học",
        "url": "https://nongnghieppho.vn/collections/che-pham-vi-sinh",
        "limit": 6,
    },
    {
        "key": "nnp_seeds",
        "type": "store_collection",
        "source_name": "Nông Nghiệp Phố",
        "category": "Hạt giống",
        "url": "https://nongnghieppho.vn/collections/hat-giong",
        "limit": 8,
    },
    {
        "key": "sitto_hot",
        "type": "store_collection",
        "source_name": "Sitto Việt Nam",
        "category": "Phân bón lá & Dinh dưỡng",
        "url": "https://sittovietnam.com/collections/hot-products",
        "limit": 8,
    },
    {
        "key": "nonggia_all",
        "type": "store_collection",
        "source_name": "VTNN Nông Gia",
        "category": "Vật tư & BVTV",
        "url": "https://vtnnnonggia.vn/collections/all",
        "limit": 8,
    },
    {
        "key": "binhdien_npk",
        "type": "html_category",
        "source_name": "Công ty CP Phân bón Bình Điền",
        "category": "Phân bón NPK",
        "url": "https://binhdien.com/sanpham/npk-dau-trau/",
        "link_pattern": r"/sanpham/npk-dau-trau/[^/]+\.html$",
        "limit": 6,
    },
    {
        "key": "songgianh_hc",
        "type": "html_category",
        "source_name": "Tổng Công ty Sông Gianh",
        "category": "Phân hữu cơ vi sinh",
        "url": "https://songgianh.com.vn/phan-huu-co-vi-sinh-c156.html",
        "link_pattern": r"-p\d+\.html$",
        "limit": 5,
    },
]

_UNIT_RE = re.compile(
    r"((?:bao|túi|gói|chai|lọ|hộp|can|xô|thùng)\s*\d+(?:[\.,]\d+)?\s*(?:kg|gram|gr|g|lít|lit|l|ml)"
    r"|\d+(?:[\.,]\d+)?\s*(?:kg|gram|gr|g|lít|lit|l|ml))",
    re.IGNORECASE,
)
_VND_RE = re.compile(r"(\d[\d\.,]{2,15})\s*(?:₫|đ|vnđ|vnd)", re.IGNORECASE)

_COMPOSITION_STOP_COLON = [
    "Cách dùng", "Cách sử dụng", "Hướng dẫn sử dụng", "Công dụng",
    "Cây trồng", "Liều lượng", "Thể tích", "Quy cách",
    "Chú ý", "Lưu ý", "Đối tượng sử dụng",
]
_COMPOSITION_STOP_PLAIN = [
    "Trở về", "Gửi bạn bè", "Bản in", "Sản phẩm cùng loại",
    "Sản phẩm liên quan", "Sản phẩm thường mua", "Hướng dẫn bảo quản",
    "Bảo quản", "Cách dùng", "Cách sử dụng", "Hướng dẫn sử dụng",
    "Quy cách đóng gói", "Hotline", "Liên hệ mua", "Địa chỉ liên hệ",
]
_USAGE_STOP_COLON = [
    "Thành phần định lượng", "Thành phần", "Hàm lượng",
    "Định lượng", "Chỉ tiêu chất lượng", "Quy cách",
]
_USAGE_STOP_PLAIN = [
    "Trở về", "Gửi bạn bè", "Bản in", "Sản phẩm cùng loại",
    "Sản phẩm liên quan", "Sản phẩm thường mua", "Hướng dẫn bảo quản",
    "Bảo quản", "Hotline", "Liên hệ mua", "Địa chỉ liên hệ",
]

_GENERIC_TITLES = {
    "công ty cổ phần phân bón bình điền",
    "phân bón bình điền",
    "tổng công ty sông gianh",
    "nông nghiệp phố",
    "sitto việt nam",
    "vtnn nông gia",
    "trang chủ",
    "sản phẩm",
    "tin hoạt động công ty",
    "sản phẩm cùng loại",
    "danh mục sản phẩm",
}


def now_vn_str() -> str:
    return datetime.now(VN_TZ).strftime("%d/%m/%Y %H:%M:%S +07")


def _truncate(text: str, max_len: int) -> str:
    cleaned = re.sub(r"\s+", " ", (text or "").strip())
    if len(cleaned) <= max_len:
        return cleaned
    return cleaned[: max_len - 1].rstrip(" ,;:-–") + "…"


def _clean_html(fragment: str, strip_chrome: bool = False) -> str:
    if not fragment:
        return ""
    soup = BeautifulSoup(fragment, "html.parser")
    drop_tags = ["script", "style", "noscript"]
    if strip_chrome:
        drop_tags.extend(["header", "nav", "footer"])
    for tag in soup(drop_tags):
        tag.decompose()

    # Giữ công thức hóa học (P2O5, K2O, H2O) và số mũ (10^6) thay vì tách khoảng trắng
    for sup in soup.find_all("sup"):
        txt = sup.get_text(strip=True)
        sup.replace_with(f"^{txt}" if txt else "")
    for sub in soup.find_all("sub"):
        txt = sub.get_text(strip=True)
        sub.replace_with(txt if txt else "")
    soup.smooth()

    text = re.sub(r"\s+", " ", soup.get_text(" ", strip=True)).strip()
    text = re.sub(r"\s*:\s*\.{3,}\s*", ": ", text)
    text = re.sub(r"\.{4,}", " ", text)
    text = re.sub(r"\s+([,;:.])", r"\1", text)
    return re.sub(r"\s+", " ", text).strip()


def _parse_price_vnd(raw: Any) -> Optional[float]:
    if raw is None:
        return None
    if isinstance(raw, (int, float)):
        val = float(raw)
        return val if 1000 <= val <= 50_000_000 else None

    s = str(raw).strip().lower()
    if not s or "liên hệ" in s:
        return None
    s = re.sub(r"(₫|đ|vnđ|vnd|/kg|/bao|/túi|/gói|/chai|\s+)", "", s)
    if not s:
        return None

    if re.fullmatch(r"\d+\.\d{1,2}", s):
        val = float(s)
    else:
        digits = re.sub(r"[^\d]", "", s)
        if not digits:
            return None
        val = float(digits)

    return val if 1000 <= val <= 50_000_000 else None


def _extract_spec_unit(title: str, variant_title: str = "") -> str:
    vt = (variant_title or "").strip()
    if vt.lower() not in {"", "default title", "default-title", "mặc định"}:
        m = _UNIT_RE.search(vt)
        if m:
            return _truncate(m.group(1), 50)
    m = _UNIT_RE.search(title or "")
    if m:
        return _truncate(m.group(1), 50)
    return "Theo quy cách nguồn"


def _strip_leading_noise(snippet: str) -> str:
    snippet = re.sub(r"^[\s:：\-–•+]+", "", snippet).strip()
    snippet = re.sub(
        r"^(?:chính\s+là|định lượng|nổi bật|chi tiết|chính)\b[\s:：\-–]*",
        "",
        snippet,
        flags=re.IGNORECASE,
    ).strip()
    return snippet


def _extract_section(
    full_text: str,
    keywords: List[str],
    fallback: str,
    stop_colon: List[str],
    stop_plain: List[str],
    max_len: int = 420,
) -> str:
    if not full_text:
        return fallback
    kw_pattern = "|".join(re.escape(k) for k in keywords)
    match = re.search(rf"\b({kw_pattern})\s*[:：\-–]?\s*(.+)", full_text, re.IGNORECASE)
    if not match:
        return fallback

    snippet = match.group(2).strip()
    parts: List[str] = []
    if stop_colon:
        colon_alt = "|".join(re.escape(k) for k in stop_colon)
        parts.append(rf"(?:^|(?<=[\s\-–•.,;%]))(?:{colon_alt})\s*[:：\-–]")
    if stop_plain:
        plain_alt = "|".join(re.escape(k) for k in stop_plain)
        parts.append(rf"\b(?:{plain_alt})\b")
    # Trường hợp "Độ ẩm: 5%. Công dụng Dinh dưỡng..." không có dấu hai chấm
    if "Công dụng" in stop_colon:
        parts.append(r"(?<=[.!?%])\s+Công dụng\b")

    if parts:
        stop_re = re.compile("|".join(parts), re.IGNORECASE)
        stop = stop_re.search(snippet)
        if stop and stop.start() > 15:
            snippet = snippet[: stop.start()].strip()

    snippet = _strip_leading_noise(snippet).rstrip(" -–•,;")
    return _truncate(snippet, max_len) if len(snippet) >= 8 else fallback


def _is_valid_live_response(resp: requests.Response, check_html: bool = True) -> bool:
    if resp.status_code != 200:
        return False
    final_path = urlparse(resp.url).path.strip("/")
    if not final_path or "404" in final_path.lower():
        return False
    if check_html:
        low_head = resp.text[:4000].lower()
        if any(m in low_head for m in ["<title>404", "không tìm thấy trang", "không có trang này", "page not found"]):
            return False
    return True


def _normalize_title_cmp(text: str) -> str:
    s = re.sub(r"\s+", " ", (text or "").strip().lower())
    s = re.sub(r"\bcp\b", "cổ phần", s)
    s = re.sub(r"[^\w\sà-ỹ]", "", s)
    return re.sub(r"\s+", " ", s).strip()


def _is_generic_title(title: str, source_name: str) -> bool:
    t = _normalize_title_cmp(title)
    if not t or len(t) < 3:
        return True
    if t == _normalize_title_cmp(source_name):
        return True
    return t in _GENERIC_TITLES


def _is_in_chrome_container(el: Any) -> bool:
    for parent in el.parents:
        pname = getattr(parent, "name", "")
        if pname in {"header", "nav", "footer"}:
            return True
        if not hasattr(parent, "get"):
            continue
        cls = " ".join(parent.get("class") or []).lower()
        pid = str(parent.get("id") or "").lower()
        if any(k in cls or k in pid for k in ("header", "navbar", "site-logo", "logo", "footer")):
            return True
    return False


def _strip_site_suffix(title: str, source_name: str) -> str:
    cleaned = re.sub(r"\s+", " ", (title or "").strip())
    for sep in (" | ", " – ", " - "):
        if sep in cleaned:
            left, right = cleaned.rsplit(sep, 1)
            r_low = right.lower()
            if len(left.strip()) >= 4 and (
                _is_generic_title(right, source_name)
                or any(k in r_low for k in ("công ty", "bình điền", "sông gianh", "nông nghiệp", "sitto", "nông gia"))
            ):
                cleaned = left.strip()
    return cleaned


def _extract_product_title(soup: BeautifulSoup, ld: Dict[str, Any], source_name: str) -> str:
    candidates: List[str] = []
    if ld.get("name"):
        candidates.append(str(ld["name"]))

    for sel in (
        "h1",
        "[class*='product-title']",
        "[class*='product_title']",
        "[class*='product-name']",
        "[class*='detail-title']",
        "[class*='title-detail']",
        "[class*='ten-sp']",
        "[class*='tensp']",
    ):
        for el in soup.select(sel)[:8]:
            if _is_in_chrome_container(el):
                continue
            txt = el.get_text(" ", strip=True)
            if txt and not _is_generic_title(txt, source_name):
                candidates.append(txt)

    og_title = soup.find("meta", attrs={"property": "og:title"})
    if og_title and og_title.get("content"):
        candidates.append(_strip_site_suffix(og_title["content"], source_name))

    if soup.title:
        candidates.append(_strip_site_suffix(soup.title.get_text(" ", strip=True), source_name))

    for sel in ("main h2", "article h2", "h2"):
        for el in soup.select(sel)[:6]:
            if _is_in_chrome_container(el):
                continue
            txt = el.get_text(" ", strip=True)
            if txt and not _is_generic_title(txt, source_name):
                candidates.append(txt)

    for cand in candidates:
        c = _truncate(cand, 200)
        if len(c) >= 3 and not _is_generic_title(c, source_name):
            return c
    return ""


def _pick_preferred_variant(variants: List[Dict[str, Any]]) -> Dict[str, Any]:
    if not variants:
        return {}

    def score(v: Dict[str, Any]) -> tuple:
        title = str(v.get("title") or "").lower()
        is_avail = 1 if v.get("available", True) else 0
        is_hcm = 1 if any(k in title for k in ("hcm", "tp.hcm", "tphcm", "hồ chí minh")) else 0
        has_price = 1 if _parse_price_vnd(v.get("price")) is not None else 0
        return (has_price, is_hcm, is_avail)

    return max(variants, key=score)


def _extract_jsonld_product(soup: BeautifulSoup) -> Dict[str, Any]:
    for script in soup.find_all("script", attrs={"type": "application/ld+json"}):
        raw = (script.string or script.get_text() or "").strip()
        if not raw:
            continue
        try:
            payload = json.loads(raw)
        except Exception:
            continue

        candidates: List[Dict[str, Any]] = []
        if isinstance(payload, dict):
            if "@graph" in payload and isinstance(payload["@graph"], list):
                candidates.extend(x for x in payload["@graph"] if isinstance(x, dict))
            else:
                candidates.append(payload)
        elif isinstance(payload, list):
            candidates.extend(x for x in payload if isinstance(x, dict))

        for node in candidates:
            ntype = node.get("@type")
            types = [t.lower() for t in ntype] if isinstance(ntype, list) else [str(ntype or "").lower()]
            if "product" not in types:
                continue
            offers = node.get("offers")
            offer_list = offers if isinstance(offers, list) else ([offers] if isinstance(offers, dict) else [])
            price = None
            for off in offer_list:
                if not isinstance(off, dict):
                    continue
                price = _parse_price_vnd(off.get("price")) or _parse_price_vnd(off.get("lowPrice"))
                if price is not None:
                    break
            return {
                "name": str(node.get("name") or "").strip(),
                "description": _clean_html(str(node.get("description") or "")),
                "price": price,
            }
    return {}


def _extract_price_from_html(soup: BeautifulSoup, jsonld_price: Optional[float]) -> Optional[float]:
    if jsonld_price is not None:
        return jsonld_price

    for prop in ("product:price:amount", "og:price:amount"):
        meta = soup.find("meta", attrs={"property": prop}) or soup.find("meta", attrs={"name": prop})
        if meta and meta.get("content"):
            val = _parse_price_vnd(meta["content"])
            if val is not None:
                return val

    for sel in (
        "[class*='price-now']",
        "[class*='product-price']",
        "[class*='current-price']",
        "[itemprop='price']",
        ".price",
    ):
        for el in soup.select(sel)[:5]:
            if el.has_attr("content"):
                val = _parse_price_vnd(el["content"])
                if val is not None:
                    return val
            m = _VND_RE.search(el.get_text(" ", strip=True))
            if m:
                val = _parse_price_vnd(m.group(1))
                if val is not None:
                    return val
    return None


def _verify_url_live(session: requests.Session, url: str) -> bool:
    try:
        resp = session.head(url, headers=HEADERS, timeout=REQUEST_TIMEOUT, allow_redirects=True)
        if resp.status_code == 405 or resp.status_code >= 400:
            resp = session.get(url, headers=HEADERS, timeout=REQUEST_TIMEOUT, allow_redirects=True)
        return _is_valid_live_response(resp, check_html=(resp.request.method == "GET"))
    except requests.RequestException:
        return False


def _crawl_store_json(session: requests.Session, source: Dict[str, Any], limit: int) -> List[Dict[str, Any]]:
    col_url = source["url"].rstrip("/")
    parsed = urlparse(col_url)
    base = f"{parsed.scheme}://{parsed.netloc}"
    json_url = f"{col_url}/products.json?limit={limit}&page=1"

    resp = session.get(json_url, headers=HEADERS, timeout=REQUEST_TIMEOUT)
    if resp.status_code != 200 or "json" not in resp.headers.get("content-type", "").lower():
        return []

    data = resp.json()
    products = data.get("products") if isinstance(data, dict) else None
    if not isinstance(products, list) or not products:
        return []

    items: List[Dict[str, Any]] = []
    for p in products[:limit]:
        handle = str(p.get("handle") or "").strip()
        title = str(p.get("title") or "").strip()
        if not handle or not title:
            continue
        product_url = f"{base}/products/{handle}"
        if not _verify_url_live(session, product_url):
            continue

        variant = _pick_preferred_variant(p.get("variants") or [])
        price = _parse_price_vnd(variant.get("price"))
        body_text = _clean_html(str(p.get("body_html") or ""))

        items.append(
            {
                "name": _truncate(title, 200),
                "category": _truncate(source["category"], 80),
                "spec_unit": _extract_spec_unit(title, str(variant.get("title") or "")),
                "ref_price": price,
                "composition": _extract_section(
                    body_text,
                    ["Thành phần định lượng", "Thành phần", "Hàm lượng", "Chỉ tiêu chất lượng"],
                    fallback=_truncate(body_text, 300) or "Xem chi tiết thành phần trên trang nguồn.",
                    stop_colon=_COMPOSITION_STOP_COLON,
                    stop_plain=_COMPOSITION_STOP_PLAIN,
                ),
                "usage_guide": _extract_section(
                    body_text,
                    ["Hướng dẫn sử dụng", "Cách dùng", "Cách sử dụng", "Công dụng", "Tác dụng"],
                    fallback="Xem hướng dẫn sử dụng chi tiết trên trang nguồn.",
                    stop_colon=_USAGE_STOP_COLON,
                    stop_plain=_USAGE_STOP_PLAIN,
                ),
                "source_name": _truncate(source["source_name"], 255),
                "source_url": product_url,
                "verified_at": now_vn_str(),
                "is_approved": True,
            }
        )
        time.sleep(CRAWL_DELAY_SEC)
    return items


def _parse_html_product_page(
    session: requests.Session,
    product_url: str,
    source_name: str,
    category: str,
    allow_price: bool = True,
) -> Optional[Dict[str, Any]]:
    try:
        resp = session.get(product_url, headers=HEADERS, timeout=REQUEST_TIMEOUT, allow_redirects=True)
    except requests.RequestException:
        return None
    if not _is_valid_live_response(resp, check_html=True):
        return None

    soup = BeautifulSoup(resp.text, "html.parser")
    ld = _extract_jsonld_product(soup)
    name = _extract_product_title(soup, ld, source_name)
    if not name:
        return None

    detail_selectors = (
        "#descTabContent",
        "#content-product-tab-1",
        "[class*='tab-content']",
        "[class*='product-desc']",
        "[class*='description']",
        "article",
        "main",
    )
    candidate_texts: List[str] = []
    seen_el_ids = set()
    for sel in detail_selectors:
        for el in soup.select(sel)[:6]:
            if id(el) in seen_el_ids:
                continue
            seen_el_ids.add(id(el))
            cleaned = _clean_html(str(el), strip_chrome=False)
            if len(cleaned) >= 20:
                candidate_texts.append(cleaned)

    body_clean = _clean_html(str(soup.body), strip_chrome=True) if soup.body else ""
    if ld.get("description"):
        candidate_texts.append(ld["description"])
    if body_clean:
        candidate_texts.append(body_clean)

    comp_fallback = "Xem chi tiết thành phần trên trang nguồn."
    comp_kws = ["Thành phần định lượng", "Thành phần", "Hàm lượng", "Chỉ tiêu chất lượng"]
    composition = comp_fallback
    for txt in candidate_texts:
        val = _extract_section(
            txt,
            comp_kws,
            fallback=comp_fallback,
            stop_colon=_COMPOSITION_STOP_COLON,
            stop_plain=_COMPOSITION_STOP_PLAIN,
        )
        if val != comp_fallback:
            composition = val
            break

    usage_fallback = "Xem hướng dẫn sử dụng chi tiết trên trang nguồn."
    usage_kws = ["Hướng dẫn sử dụng", "Cách sử dụng", "Cách dùng", "Công dụng", "Tác dụng", "Đặc tính"]
    usage_guide = usage_fallback
    for txt in candidate_texts:
        val = _extract_section(
            txt,
            usage_kws,
            fallback=usage_fallback,
            stop_colon=_USAGE_STOP_COLON,
            stop_plain=_USAGE_STOP_PLAIN,
        )
        if val != usage_fallback:
            usage_guide = val
            break

    if usage_guide == usage_fallback:
        detail_only = candidate_texts[:-1] if body_clean else candidate_texts
        for txt in detail_only:
            val = _extract_section(
                txt,
                ["Đặc biệt"],
                fallback=usage_fallback,
                stop_colon=_USAGE_STOP_COLON,
                stop_plain=_USAGE_STOP_PLAIN,
            )
            if val != usage_fallback:
                usage_guide = val
                break

    price = _extract_price_from_html(soup, ld.get("price")) if allow_price else None

    return {
        "name": name,
        "category": _truncate(category, 80),
        "spec_unit": _extract_spec_unit(name),
        "ref_price": price,
        "composition": composition,
        "usage_guide": usage_guide,
        "source_name": _truncate(source_name, 255),
        "source_url": resp.url,
        "verified_at": now_vn_str(),
        "is_approved": True,
    }


def _crawl_collection_html_fallback(
    session: requests.Session,
    url: str,
    link_pattern: str,
    source_name: str,
    category: str,
    limit: int,
    allow_price: bool = True,
) -> List[Dict[str, Any]]:
    resp = session.get(url, headers=HEADERS, timeout=REQUEST_TIMEOUT, allow_redirects=True)
    if not _is_valid_live_response(resp, check_html=True):
        return []

    soup = BeautifulSoup(resp.text, "html.parser")
    pat = re.compile(link_pattern, re.IGNORECASE)
    base_host = urlparse(resp.url).netloc.lower()

    found_links: List[str] = []
    seen = set()
    for a in soup.find_all("a", href=True):
        full = urljoin(resp.url, a["href"]).split("#")[0].split("?")[0]
        p = urlparse(full)
        if p.netloc.lower() != base_host:
            continue
        if pat.search(p.path) and full not in seen:
            seen.add(full)
            found_links.append(full)
        if len(found_links) >= limit:
            break

    items: List[Dict[str, Any]] = []
    for link in found_links:
        parsed_item = _parse_html_product_page(session, link, source_name, category, allow_price=allow_price)
        if parsed_item:
            items.append(parsed_item)
        time.sleep(CRAWL_DELAY_SEC)
    return items


def crawl_all_sources(limit_override: Optional[int] = None) -> Dict[str, Any]:
    started_at = now_vn_str()
    session = requests.Session()
    collected: List[Dict[str, Any]] = []
    per_source: List[Dict[str, Any]] = []

    for src in SOURCES:
        key = src["key"]
        limit = limit_override or int(src.get("limit", 8))
        items: List[Dict[str, Any]] = []
        mode = src["type"]
        err_msg = None

        try:
            if src["type"] == "store_collection":
                items = _crawl_store_json(session, src, limit)
                if not items:
                    mode = "store_html_fallback"
                    items = _crawl_collection_html_fallback(
                        session=session,
                        url=src["url"],
                        link_pattern=r"^/products/[^/]+$",
                        source_name=src["source_name"],
                        category=src["category"],
                        limit=limit,
                        allow_price=True,
                    )
            elif src["type"] == "html_category":
                items = _crawl_collection_html_fallback(
                    session=session,
                    url=src["url"],
                    link_pattern=src["link_pattern"],
                    source_name=src["source_name"],
                    category=src["category"],
                    limit=limit,
                    allow_price=False,
                )
        except Exception as exc:
            err_msg = f"{type(exc).__name__}: {exc}"
            logger.warning("Crawl source %s failed: %s", key, err_msg)

        collected.extend(items)
        per_source.append(
            {
                "key": key,
                "source_name": src["source_name"],
                "mode": mode,
                "fetched": len(items),
                "with_price": sum(1 for x in items if x["ref_price"] is not None),
                "error": err_msg,
            }
        )

    return {
        "started_at": started_at,
        "finished_at": now_vn_str(),
        "items": collected,
        "per_source": per_source,
    }


def sync_supplies_to_db(db: Session, limit_override: Optional[int] = None) -> Dict[str, Any]:
    if not _CRAWL_LOCK.acquire(blocking=False):
        return {"status": "busy", "detail": "Đang có tiến trình crawl khác chạy, vui lòng thử lại sau ít phút."}

    try:
        report = crawl_all_sources(limit_override=limit_override)
        items = report.pop("items")

        removed_mock = (
            db.query(MaterialItemModel)
            .filter(MaterialItemModel.source_url.in_(LEGACY_MOCK_URLS))
            .delete(synchronize_session=False)
        )

        inserted = 0
        updated = 0
        seen_urls = set()

        for data in items:
            url = data["source_url"]
            if url in seen_urls:
                continue
            seen_urls.add(url)

            existing = (
                db.query(MaterialItemModel)
                .filter(MaterialItemModel.source_url == url)
                .first()
            )
            if existing:
                existing.name = data["name"]
                existing.category = data["category"]
                existing.spec_unit = data["spec_unit"]
                existing.ref_price = data["ref_price"]
                existing.composition = data["composition"]
                existing.usage_guide = data["usage_guide"]
                existing.source_name = data["source_name"]
                existing.verified_at = data["verified_at"]
                existing.is_approved = True
                updated += 1
            else:
                db.add(MaterialItemModel(**data))
                inserted += 1

        db.commit()
        return {
            "status": "ok",
            "inserted": inserted,
            "updated": updated,
            "removed_mock": removed_mock,
            "total_in_db": db.query(MaterialItemModel).count(),
            **report,
        }
    finally:
        _CRAWL_LOCK.release()


def _scheduler_loop(interval_hours: int) -> None:
    time.sleep(3)
    while True:
        db = SessionLocal()
        try:
            total = db.query(MaterialItemModel).count()
            has_mock = (
                db.query(MaterialItemModel)
                .filter(MaterialItemModel.source_url.in_(LEGACY_MOCK_URLS))
                .count()
                > 0
            )
            if total == 0 or has_mock:
                logger.info("Bắt đầu crawl vật tư nông nghiệp lần đầu...")
                result = sync_supplies_to_db(db)
                logger.info("Kết quả crawl lần đầu: %s", result)
        except Exception as exc:
            logger.exception("Lỗi trong vòng lặp crawl vật tư: %s", exc)
        finally:
            db.close()

        time.sleep(max(1, interval_hours) * 3600)
        db = SessionLocal()
        try:
            result = sync_supplies_to_db(db)
            logger.info("Kết quả crawl định kỳ: %s", result)
        except Exception as exc:
            logger.exception("Lỗi crawl định kỳ: %s", exc)
        finally:
            db.close()


def start_supply_scheduler(interval_hours: int = 12) -> None:
    t = threading.Thread(
        target=_scheduler_loop,
        args=(interval_hours,),
        daemon=True,
        name="supply-crawler-scheduler",
    )
    t.start()