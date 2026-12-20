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

# Các URL dữ liệu mẫu viết cứng trước đây cần dọn khỏi DB
LEGACY_MOCK_URLS = {
    "https://binhdien.com/san-pham/dau-trau-20-20-15-te",
    "https://dpm.vn/san-pham/npk-phu-my-16-16-8",
    "https://songgianh.com.vn/phan-huu-co-vi-sinh",
}

# Danh sách nguồn thật đã xác minh
SOURCES: List[Dict[str, Any]] = [
    # --- Nguồn bán lẻ có niêm yết giá thật ---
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
    # --- Nguồn hãng sản xuất chính thức (thành phần & HDSD; giá để None nếu không niêm yết) ---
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
        "key": "dpm_npk",
        "type": "html_urls",
        "source_name": "PVFCCo – Phân bón Phú Mỹ",
        "category": "Phân bón NPK",
        "urls": [
            "https://dpm.vn/san-pham/npk-phu-my-16-16-813ste-43",
            "https://dpm.vn/san-pham/npk-phu-my-16-16-8te-94",
        ],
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


def now_vn_str() -> str:
    return datetime.now(VN_TZ).strftime("%d/%m/%Y %H:%M:%S +07")


def _truncate(text: str, max_len: int) -> str:
    cleaned = re.sub(r"\s+", " ", (text or "").strip())
    if len(cleaned) <= max_len:
        return cleaned
    return cleaned[: max_len - 1].rstrip() + "…"


def _clean_html(fragment: str) -> str:
    if not fragment:
        return ""
    soup = BeautifulSoup(fragment, "html.parser")
    for tag in soup(["script", "style", "noscript"]):
        tag.decompose()
    return re.sub(r"\s+", " ", soup.get_text(" ", strip=True)).strip()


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

    # Dạng số thập phân chuẩn JSON ví dụ "79000.00"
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


def _extract_section(full_text: str, keywords: List[str], fallback: str, max_len: int = 420) -> str:
    if not full_text:
        return fallback
    kw_pattern = "|".join(re.escape(k) for k in keywords)
    match = re.search(rf"({kw_pattern})\s*[:\-–]?\s*(.+)", full_text, re.IGNORECASE)
    if match:
        snippet = match.group(2).strip()
        # Cắt bớt khi gặp tiêu đề mục khác phổ biến
        stop = re.search(
            r"\b(Hướng dẫn bảo quản|Bảo quản|Sản phẩm liên quan|Sản phẩm thường mua|Hotline|Địa chỉ|Liên hệ mua)\b",
            snippet,
            re.IGNORECASE,
        )
        if stop and stop.start() > 20:
            snippet = snippet[: stop.start()].strip()
        return _truncate(snippet, max_len)
    return fallback


def _is_valid_live_response(resp: requests.Response, check_html: bool = True) -> bool:
    if resp.status_code != 200:
        return False
    final_path = urlparse(resp.url).path.strip("/")
    if not final_path:
        # Bị chuyển hướng về trang chủ "/"
        return False
    if "404" in final_path.lower():
        return False
    if check_html:
        low_head = resp.text[:4000].lower()
        if any(marker in low_head for marker in ["<title>404", "không tìm thấy trang", "không có trang này", "page not found"]):
            return False
    return True


def _pick_preferred_variant(variants: List[Dict[str, Any]]) -> Dict[str, Any]:
    if not variants:
        return {}
    # Ưu tiên biến thể khu vực TP.HCM và còn hàng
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

    # Ưu tiên tìm giá ở các khối CSS phổ biến của trang sản phẩm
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

    # Không tìm giá bừa trên toàn trang vì dễ nhầm khuyến mãi/giá ship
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
                    ["Thành phần", "Hàm lượng", "Định lượng"],
                    fallback=_truncate(body_text, 300) or "Xem chi tiết thành phần trên trang nguồn.",
                ),
                "usage_guide": _extract_section(
                    body_text,
                    ["Hướng dẫn sử dụng", "Cách dùng", "Cách sử dụng", "Công dụng", "Liều lượng"],
                    fallback="Xem hướng dẫn sử dụng chi tiết trên trang nguồn.",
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

    h1 = soup.find("h1")
    og_title = soup.find("meta", attrs={"property": "og:title"})
    raw_name = (
        ld.get("name")
        or (h1.get_text(" ", strip=True) if h1 else "")
        or (og_title["content"].strip() if og_title and og_title.get("content") else "")
    )
    name = _truncate(raw_name, 200)
    if not name or len(name) < 3:
        return None

    # Gom nội dung chính để tách thành phần & hướng dẫn sử dụng
    main_el = (
        soup.select_one("[class*='product-desc']")
        or soup.select_one("[class*='description']")
        or soup.select_one("article")
        or soup.select_one("main")
        or soup.body
    )
    body_text = _clean_html(str(main_el)) if main_el else ""
    if not body_text:
        body_text = ld.get("description") or ""

    price = _extract_price_from_html(soup, ld.get("price")) if allow_price else None

    return {
        "name": name,
        "category": _truncate(category, 80),
        "spec_unit": _extract_spec_unit(name),
        "ref_price": price,
        "composition": _extract_section(
            body_text,
            ["Thành phần định lượng", "Thành phần", "Hàm lượng"],
            fallback="Xem chi tiết thành phần trên trang nguồn.",
        ),
        "usage_guide": _extract_section(
            body_text,
            ["Hướng dẫn sử dụng", "Cách sử dụng", "Cách dùng", "Công dụng", "Tác dụng"],
            fallback="Xem hướng dẫn sử dụng chi tiết trên trang nguồn.",
        ),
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
                # Ưu tiên JSON công khai; rỗng hoặc bị chặn thì fallback HTML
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
            elif src["type"] == "html_urls":
                for u in src["urls"]:
                    parsed_item = _parse_html_product_page(
                        session, u, src["source_name"], src["category"], allow_price=False
                    )
                    if parsed_item:
                        items.append(parsed_item)
                    time.sleep(CRAWL_DELAY_SEC)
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

        # Xóa dữ liệu mẫu hardcode cũ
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
    # Chờ API khởi động xong rồi mới crawl nếu DB trống hoặc còn link mẫu cũ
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
        # Các chu kỳ kế tiếp luôn cập nhật giá mới nhất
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