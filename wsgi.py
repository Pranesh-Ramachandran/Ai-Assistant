"""WSGI entrypoint for production servers.

Example:
  waitress-serve --host=127.0.0.1 --port=5000 wsgi:app
"""

from jarvis.ui.app import app

