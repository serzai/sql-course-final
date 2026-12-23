import os
from pathlib import Path
from superset.config import THEME_DEFAULT

APP_NAME = "ВШЭ SQL"
APP_ICON = "/hse-sql.svg"
LOGO_TARGET_PATH = "/demo/"
THEME_DARK = None
THEME_DEFAULT["token"].update(
    brandAppName=APP_NAME, brandLogoAlt=APP_NAME, brandLogoUrl=APP_ICON,
    brandLogoHref=LOGO_TARGET_PATH, brandLogoHeight="36px", brandLogoMargin="6px 0",
)

runtime = Path(__file__).parent / ".runtime"
SECRET_KEY = (runtime / "secret").read_text()
SQLALCHEMY_DATABASE_URI = f"sqlite:///{runtime / 'superset.db'}"
TALISMAN_ENABLED = False
WTF_CSRF_ENABLED = True
if os.getenv("CODESPACE_NAME"):
    ENABLE_PROXY_FIX = True
    PROXY_FIX_CONFIG = {"x_for": 0, "x_proto": 1, "x_host": 1, "x_port": 0, "x_prefix": 0}
    SESSION_COOKIE_SECURE = True
FILTER_STATE_CACHE_CONFIG = {"CACHE_TYPE": "SimpleCache"}
EXPLORE_FORM_DATA_CACHE_CONFIG = {"CACHE_TYPE": "SimpleCache"}
BABEL_DEFAULT_LOCALE = "ru"
LANGUAGES = {"ru": {"flag": "ru", "name": "Русский"}, "en": {"flag": "us", "name": "English"}}
