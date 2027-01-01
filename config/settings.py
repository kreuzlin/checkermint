"""Django settings.

All environment-specific values come from environment variables (see
`.env.example`). There is a single settings module; development and
production differ only in their environment.
"""

import sys
from pathlib import Path

import environ

BASE_DIR = Path(__file__).resolve().parent.parent

env = environ.Env(
    DEBUG=(bool, False),
    ALLOWED_HOSTS=(list, []),
    CSRF_TRUSTED_ORIGINS=(list, []),
)

# Read a local .env file if present. In Docker the variables are injected by
# Compose instead, so a missing file is fine.
environ.Env.read_env(BASE_DIR / ".env")

# --- Core -----------------------------------------------------------------

SECRET_KEY = env("SECRET_KEY")
DEBUG = env("DEBUG")
ALLOWED_HOSTS = env("ALLOWED_HOSTS")
CSRF_TRUSTED_ORIGINS = env("CSRF_TRUSTED_ORIGINS")

INSTALLED_APPS = [
    # First, so its templates can override Django's (e.g. admin templates).
    "core",
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    # Project apps
    "accounts",
    "tasks",
    "badges",
    "submissions",
    "hints",
    "overviews",
    "notifications",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    # Serves static files in production (Gunicorn does not).
    "whitenoise.middleware.WhiteNoiseMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    # X-Robots-Tag: noindex, nofollow on every response (brief, 4.7).
    "core.middleware.NoIndexMiddleware",
]

ROOT_URLCONF = "config.urls"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
                "core.context_processors.site",
            ],
        },
    },
]

WSGI_APPLICATION = "config.wsgi.application"

# --- Database -------------------------------------------------------------

# PostgreSQL only (ADR 0003), e.g. postgres://user:password@db:5432/app
DATABASES = {"default": env.db("DATABASE_URL")}
DATABASES["default"]["CONN_MAX_AGE"] = env.int("DB_CONN_MAX_AGE", default=60)
DATABASES["default"]["CONN_HEALTH_CHECKS"] = True

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# --- Authentication -------------------------------------------------------

# Tests only: a fast password hasher (config/test_runner.py, #117). The
# live site keeps Django's default hashers (PBKDF2).
TEST_RUNNER = "config.test_runner.FastPasswordHasherRunner"

AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"
    },
    # Participants (children) 6 characters, staff 8 (brief, section 11).
    {"NAME": "accounts.password_validation.RoleMinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

# --- Login and sessions ---------------------------------------------------

LOGIN_URL = "accounts:login"
LOGIN_REDIRECT_URL = "core:home"
LOGOUT_REDIRECT_URL = "core:home"
# "Angemeldet bleiben": 30 days. Without it, the session ends when the
# browser closes (accounts.views.LoginView).
SESSION_COOKIE_AGE = 60 * 60 * 24 * 30

# --- Internationalisation -------------------------------------------------

# Website language: German (Swiss spelling). Adjust per project.
LANGUAGE_CODE = "de-ch"
TIME_ZONE = "Europe/Zurich"
USE_I18N = True
USE_TZ = True

# --- Static and media files -----------------------------------------------

STATIC_URL = "static/"
STATIC_ROOT = env.path("STATIC_ROOT", default=BASE_DIR / "staticfiles")

MEDIA_URL = "media/"
MEDIA_ROOT = env.path("MEDIA_ROOT", default=BASE_DIR / "media")

# Upload limits per file for submissions (brief 5.7). Caddy limits the whole
# request on top of this (#25).
UPLOAD_MAX_PHOTO_MB = env.int("UPLOAD_MAX_PHOTO_MB", default=15)
UPLOAD_MAX_FILE_MB = env.int("UPLOAD_MAX_FILE_MB", default=20)
# Limit per request, enforced by Caddy (server/app/Caddyfile); known here for
# the startup check and the help texts.
UPLOAD_MAX_REQUEST_MB = env.int("UPLOAD_MAX_REQUEST_MB", default=100)

# Static files get hashed names and are pre-compressed at build time, so they
# can be cached forever. The manifest only exists after collectstatic (image
# build); tests run without it and use the plain storage.
STORAGES = {
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {
        "BACKEND": "whitenoise.storage.CompressedManifestStaticFilesStorage"
    },
}
if "test" in sys.argv[1:2]:
    STORAGES["staticfiles"]["BACKEND"] = (
        "django.contrib.staticfiles.storage.StaticFilesStorage"
    )

# --- Site -----------------------------------------------------------------

SITE_NAME = "Trainingsplattform des VRoboT"
SITE_SHORT_NAME = "Checkermint"
# Document title of the home page; other pages use "<page> – <short name>".
SITE_TITLE = f"{SITE_SHORT_NAME} – {SITE_NAME}"
# Default meta description for pages that do not set their own.
SITE_DESCRIPTION = "Checkermint ist die Trainingsplattform des Robotikvereins VRoboT: Aufgaben lösen, Feedback von den Coaches erhalten und Level für Level weiterkommen."

# Operator and privacy contact, shown on the imprint and privacy pages (#47).
CLUB_NAME = "Verein Robotik Talente (VRoboT)"
PRIVACY_EMAIL = "privacy@checkermint.ch"
# Git commit of the running image (Dockerfile build arg GIT_COMMIT, set by CI),
# shown at /version. "dev" for local builds.
APP_COMMIT = env("APP_COMMIT", default="dev")

# GearsBot simulator (ADR 0019): its origin, e.g. https://sim.checkermint.ch.
# Empty: no simulator (no button, no CORS, no paragraph on the privacy page).
SIMULATOR_URL = env("SIMULATOR_URL", default="").rstrip("/")
# Pinned GearsBot commit, shown on the imprint (ADR 0022). The app image
# contains only this file of sim/ (.dockerignore).
_gearsbot_pin = BASE_DIR / "sim" / "gears" / "UPSTREAM"
GEARSBOT_COMMIT = _gearsbot_pin.read_text().strip() if _gearsbot_pin.exists() else ""

# --- Email ----------------------------------------------------------------

# Development prints emails to the console; production uses SMTP (.env).
EMAIL_BACKEND = env(
    "EMAIL_BACKEND", default="django.core.mail.backends.console.EmailBackend"
)
EMAIL_HOST = env("EMAIL_HOST", default="")
EMAIL_PORT = env.int("EMAIL_PORT", default=465)
EMAIL_HOST_USER = env("EMAIL_HOST_USER", default="")
EMAIL_HOST_PASSWORD = env("EMAIL_HOST_PASSWORD", default="")
EMAIL_USE_SSL = env.bool("EMAIL_USE_SSL", default=True)
EMAIL_USE_TLS = env.bool("EMAIL_USE_TLS", default=False)
DEFAULT_FROM_EMAIL = env("DEFAULT_FROM_EMAIL", default="webmaster@localhost")
SERVER_EMAIL = DEFAULT_FROM_EMAIL
# Receive a mail when a deploy fails (server/app/deploy.sh).
DEPLOY_ALERT_RECIPIENTS = env.list("DEPLOY_ALERT_RECIPIENTS", default=[])

# --- Logging --------------------------------------------------------------

# Log to stdout/stderr; Docker collects the output.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "root": {"handlers": ["console"], "level": "INFO"},
    "loggers": {
        # 404/403 are expected noise; access logs come from Caddy.
        "django.request": {"level": "ERROR"},
    },
}

# --- Security (production) ------------------------------------------------

# Caddy terminates TLS and forwards the original scheme.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

if not DEBUG:
    SESSION_COOKIE_SECURE = True
    CSRF_COOKIE_SECURE = True
    SECURE_CONTENT_TYPE_NOSNIFF = True
    SECURE_REFERRER_POLICY = "same-origin"
