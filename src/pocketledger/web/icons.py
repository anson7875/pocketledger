"""Local Zero-CDN SVG icons for PocketLedger (Lucide Icons, ISC / MIT License).

Lucide Icons — Copyright (c) 2026 Lucide Icons and Contributors (ISC License).
Feather-derived icons (including shopping-bag) —
Copyright (c) 2013-present Cole Bemis (MIT License).
"""

from markupsafe import Markup

_LUCIDE_PATHS: dict[str, Markup] = {
    "settings": Markup(
        '<path d="M9.671 4.136a2.34 2.34 0 0 1 4.659 0 2.34 2.34 0 0 0 3.319 1.915 '
        "2.34 2.34 0 0 1 2.33 4.033 2.34 2.34 0 0 0 0 3.831 "
        "2.34 2.34 0 0 1-2.33 4.033 2.34 2.34 0 0 0-3.319 1.915 "
        "2.34 2.34 0 0 1-4.659 0 2.34 2.34 0 0 0-3.32-1.915 "
        "2.34 2.34 0 0 1-2.33-4.033 2.34 2.34 0 0 0 0-3.831A2.34 2.34 0 0 1 6.35 6.051"
        'a2.34 2.34 0 0 0 3.319-1.915"></path>'
        '<circle cx="12" cy="12" r="3"></circle>'
    ),
    "arrow-left-right": Markup(
        '<path d="M8 3 4 7l4 4"></path>'
        '<path d="M4 7h16"></path>'
        '<path d="m16 21 4-4-4-4"></path>'
        '<path d="M20 17H4"></path>'
    ),
    "croissant": Markup(
        '<path d="M10.2 18H4.774a1.5 1.5 0 0 1-1.352-.97 11 11 0 0 1 .132-6.487"></path>'
        '<path d="M18 10.2V4.774a1.5 1.5 0 0 0-.97-1.352 11 11 0 0 0-6.486.132"></path>'
        '<path d="M18 5a4 3 0 0 1 4 3 2 2 0 0 1-2 2 10 10 0 0 0-5.139 1.42"></path>'
        '<path d="M5 18a3 4 0 0 0 3 4 2 2 0 0 0 2-2 10 10 0 0 1 1.42-5.14"></path>'
        '<path d="M8.709 2.554a10 10 0 0 0-6.155 6.155 1.5 1.5 0 0 0 .676 1.626l9.807 5.42'
        'a2 2 0 0 0 2.718-2.718l-5.42-9.807a1.5 1.5 0 0 0-1.626-.676"></path>'
    ),
    "train-front": Markup(
        '<path d="M8 3.1V7a4 4 0 0 0 8 0V3.1"></path>'
        '<path d="m9 15-1-1"></path>'
        '<path d="m15 15 1-1"></path>'
        '<path d="M9 19c-2.8 0-5-2.2-5-5v-4a8 8 0 0 1 16 0v4c0 2.8-2.2 5-5 5Z"></path>'
        '<path d="m8 19-2 3"></path>'
        '<path d="m16 19 2 3"></path>'
    ),
    "shopping-bag": Markup(
        '<path d="M16 10a4 4 0 0 1-8 0"></path>'
        '<path d="M3.103 6.034h17.794"></path>'
        '<path d="M3.4 5.467a2 2 0 0 0-.4 1.2V20a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2V6.667'
        'a2 2 0 0 0-.4-1.2l-2-2.667A2 2 0 0 0 17 2H7a2 2 0 0 0-1.6.8z"></path>'
    ),
    "shopping-basket": Markup(
        '<path d="m15 11-1 9"></path>'
        '<path d="m19 11-4-7"></path>'
        '<path d="M2 11h20"></path>'
        '<path d="m3.5 11 1.6 7.4a2 2 0 0 0 2 1.6h9.8a2 2 0 0 0 2-1.6l1.7-7.4"></path>'
        '<path d="M4.5 15.5h15"></path>'
        '<path d="m5 11 4-7"></path>'
        '<path d="m9 11 1 9"></path>'
    ),
    "gamepad-2": Markup(
        '<line x1="6" x2="10" y1="11" y2="11"></line>'
        '<line x1="8" x2="8" y1="9" y2="13"></line>'
        '<line x1="15" x2="15.01" y1="12" y2="12"></line>'
        '<line x1="18" x2="18.01" y1="10" y2="10"></line>'
        '<path d="M17.32 5H6.68a4 4 0 0 0-3.978 3.59l-.017.152C2.604 9.416 2 14.456 2 16'
        "a3 3 0 0 0 3 3c1 0 1.5-.5 2-1l1.414-1.414A2 2 0 0 1 9.828 16h4.344"
        "a2 2 0 0 1 1.414.586L17 18c.5.5 1 1 2 1a3 3 0 0 0 3-3c0-1.545-.604-6.584-.685-7.258"
        'q-.01-.075-.017-.151A4 4 0 0 0 17.32 5"></path>'
    ),
    "house": Markup(
        '<path d="M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8"></path>'
        '<path d="M3 10a2 2 0 0 1 .709-1.528l7-6a2 2 0 0 1 2.582 0l7 6'
        'A2 2 0 0 1 21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"></path>'
    ),
    "heart-pulse": Markup(
        '<path d="M2 9.5a5.5 5.5 0 0 1 9.591-3.676.56.56 0 0 0 .818 0A5.49 5.49 0 0 1 22 9.5'
        'c0 2.29-1.5 4-3 5.5l-5.492 5.313a2 2 0 0 1-3 .019L5 15c-1.5-1.5-3-3.2-3-5.5"></path>'
        '<path d="M3.22 13H9.5l.5-1 2 4.5 2-7 1.5 3.5h5.27"></path>'
    ),
    "tag": Markup(
        '<path d="M12.586 2.586A2 2 0 0 0 11.172 2H4a2 2 0 0 0-2 2v7.172'
        "a2 2 0 0 0 .586 1.414l8.704 8.704a2.426 2.426 0 0 0 3.42 0l6.58-6.58"
        'a2.426 2.426 0 0 0 0-3.42z"></path>'
        '<circle cx="7.5" cy="7.5" r=".5" fill="currentColor"></circle>'
    ),
    "briefcase": Markup(
        '<path d="M16 20V4a2 2 0 0 0-2-2h-4a2 2 0 0 0-2 2v16"></path>'
        '<rect width="20" height="14" x="2" y="6" rx="2"></rect>'
    ),
    "gift": Markup(
        '<path d="M12 7v14"></path>'
        '<path d="M20 11v8a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2v-8"></path>'
        '<path d="M7.5 7a1 1 0 0 1 0-5A4.8 8 0 0 1 12 7a4.8 8 0 0 1 4.5-5 1 1 0 0 1 0 5"></path>'
        '<rect x="3" y="7" width="18" height="4" rx="1"></rect>'
    ),
    "laptop": Markup(
        '<path d="M18 5a2 2 0 0 1 2 2v8.526a2 2 0 0 0 .212.897l1.068 2.127'
        "a1 1 0 0 1-.9 1.45H3.62a1 1 0 0 1-.9-1.45l1.068-2.127A2 2 0 0 0 4 15.526V7"
        'a2 2 0 0 1 2-2z"></path>'
        '<path d="M20.054 15.987H3.946"></path>'
    ),
    "piggy-bank": Markup(
        '<path d="M11 17h3v2a1 1 0 0 0 1 1h2a1 1 0 0 0 1-1v-3a3.16 3.16 0 0 0 2-2h1'
        "a1 1 0 0 0 1-1v-2a1 1 0 0 0-1-1h-1a5 5 0 0 0-2-4V3a4 4 0 0 0-3.2 1.6"
        'l-.3.4H11a6 6 0 0 0-6 6v1a5 5 0 0 0 2 4v3a1 1 0 0 0 1 1h2a1 1 0 0 0 1-1z"></path>'
        '<path d="M16 10h.01"></path>'
        '<path d="M2 8v1a2 2 0 0 0 2 2h1"></path>'
    ),
    "coffee": Markup(
        '<path d="M10 2v2"></path>'
        '<path d="M14 2v2"></path>'
        '<path d="M16 8a1 1 0 0 1 1 1v8a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4V9a1 1 0 0 1 1-1h14'
        'a4 4 0 1 1 0 8h-1"></path>'
        '<path d="M6 2v2"></path>'
    ),
    "plane": Markup(
        '<path d="M17.8 19.2 16 11l3.5-3.5C21 6 21.5 4 21 3c-1-.5-3 0-4.5 1.5L13 8 '
        "4.8 6.2c-.5-.1-.9.1-1.1.5l-.3.5c-.2.5-.1 1 .3 1.3L9 12l-2 3H4l-1 1 3 2 2 3 "
        '1-1v-3l3-2 3.5 5.3c.3.4.8.5 1.3.3l.5-.2c.4-.3.6-.7.5-1.2"></path>'
    ),
}

_EXACT_CATEGORY_ICONS: dict[str, str] = {
    "餐飲": "croissant",
    "交通": "train-front",
    "購物": "shopping-bag",
    "日用": "shopping-basket",
    "娛樂": "gamepad-2",
    "居家": "house",
    "醫療": "heart-pulse",
    "其他": "tag",
    "薪資": "briefcase",
    "獎金": "gift",
    "兼職": "laptop",
    "利息": "piggy-bank",
}

_KEYWORD_CATEGORY_ICONS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("coffee", ("咖啡", "茶飲", "飲料", "飲品", "奶茶")),
    ("plane", ("旅行", "旅遊", "機票", "出國", "酒店")),
    ("croissant", ("餐飲", "飲食", "早餐", "午餐", "晚餐", "麵包", "外賣", "食")),
    ("train-front", ("交通", "地鐵", "港鐵", "巴士", "車", "的士")),
    ("shopping-bag", ("購物", "網購", "服飾", "買")),
    ("shopping-basket", ("日用", "超市", "雜貨", "生活")),
    ("gamepad-2", ("娛樂", "遊戲", "電影", "休閒", "ktv")),
    ("house", ("居家", "房租", "租金", "水電", "家具", "住")),
    ("heart-pulse", ("醫療", "健康", "藥", "診所", "保險")),
    ("briefcase", ("薪資", "工資", "月薪", "人工")),
    ("gift", ("獎金", "紅包", "利是", "禮物")),
    ("laptop", ("兼職", "副業", "外快", "接案")),
    ("piggy-bank", ("利息", "投資", "股息", "儲蓄", "退款")),
)

_ICON_BADGE_CLASSES: dict[str, str] = {
    "croissant": "bg-orange-50 text-orange-600 dark:bg-orange-500/15 dark:text-orange-400",
    "coffee": "bg-orange-50 text-orange-600 dark:bg-orange-500/15 dark:text-orange-400",
    "train-front": "bg-sky-50 text-sky-600 dark:bg-sky-500/15 dark:text-sky-400",
    "plane": "bg-sky-50 text-sky-600 dark:bg-sky-500/15 dark:text-sky-400",
    "shopping-bag": "bg-pink-50 text-pink-600 dark:bg-pink-500/15 dark:text-pink-400",
    "shopping-basket": "bg-teal-50 text-teal-600 dark:bg-teal-500/15 dark:text-teal-400",
    "gamepad-2": "bg-violet-50 text-violet-600 dark:bg-violet-500/15 dark:text-violet-400",
    "house": "bg-indigo-50 text-indigo-600 dark:bg-indigo-500/15 dark:text-indigo-400",
    "heart-pulse": "bg-rose-50 text-rose-600 dark:bg-rose-500/15 dark:text-rose-400",
    "briefcase": "bg-emerald-50 text-emerald-600 dark:bg-emerald-500/15 dark:text-emerald-400",
    "gift": "bg-orange-50 text-orange-600 dark:bg-orange-500/15 dark:text-orange-400",
    "laptop": "bg-sky-50 text-sky-600 dark:bg-sky-500/15 dark:text-sky-400",
    "piggy-bank": "bg-emerald-50 text-emerald-600 dark:bg-emerald-500/15 dark:text-emerald-400",
    "arrow-left-right": "bg-sky-50 text-sky-600 dark:bg-sky-500/15 dark:text-sky-400",
    "tag": "bg-slate-100 text-slate-600 dark:bg-slate-700/40 dark:text-slate-300",
}


def resolve_category_icon_name(category_name: str | None, *, tx_type: str | None = None) -> str:
    """Resolve the Lucide icon key for a Transaction type or Category name."""
    if tx_type == "transfer":
        return "arrow-left-right"
    cleaned = (category_name or "").strip()
    if not cleaned:
        return "tag"
    exact = _EXACT_CATEGORY_ICONS.get(cleaned)
    if exact is not None:
        return exact
    lowered = cleaned.lower()
    for icon_name, keywords in _KEYWORD_CATEGORY_ICONS:
        if any(kw in lowered for kw in keywords):
            return icon_name
    return "tag"


_SVG_TEMPLATE = Markup(
    '<svg class="{css_class}" viewBox="0 0 24 24" fill="none" stroke="currentColor" '
    'stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'
    "{inner}</svg>"
)


def render_icon(icon_name: str, *, css_class: str = "h-4 w-4") -> Markup:
    """Render a local Zero-CDN Lucide SVG icon as safe HTML Markup."""
    inner = _LUCIDE_PATHS.get(icon_name, _LUCIDE_PATHS["tag"])
    return _SVG_TEMPLATE.format(css_class=css_class, inner=inner)


def render_category_icon(
    category_name: str | None,
    *,
    tx_type: str | None = None,
    css_class: str = "h-4 w-4",
) -> Markup:
    """Render the resolved Category or Transfer Lucide icon SVG."""
    return render_icon(
        resolve_category_icon_name(category_name, tx_type=tx_type),
        css_class=css_class,
    )


def category_icon_badge_classes(
    category_name: str | None,
    *,
    tx_type: str | None = None,
) -> str:
    """Return Tailwind pastel pill classes matching the Category or Transfer icon."""
    icon_name = resolve_category_icon_name(category_name, tx_type=tx_type)
    return _ICON_BADGE_CLASSES.get(
        icon_name,
        "bg-slate-100 text-slate-600 dark:bg-slate-700/40 dark:text-slate-300",
    )
