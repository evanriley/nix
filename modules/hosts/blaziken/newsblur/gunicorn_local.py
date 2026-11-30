from config.gunicorn_conf import *  # noqa: F403

bind = "0.0.0.0:8000"
workers = 2
reload = False
