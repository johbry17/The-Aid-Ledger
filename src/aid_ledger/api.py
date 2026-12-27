"""
ForeignAssistance.gov API client.

Provides a requests-based client with automatic retry/backoff for fetching:
  - complete-data endpoint: transaction-level records, paginated
  - by-country endpoint: official aggregate totals by country, used for validation
  - frontend JS asset: reporting metadata (status date, latest complete FY)

The API base URL is https://foreignassistance.gov/api/data-api. All endpoints
return JSON with a `data` array and a `page_info` object. The client handles
pagination transparently and collects all pages before returning.
"""

from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from typing import Any

import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry


API_BASE_URL = "https://foreignassistance.gov/api/data-api"
FRONTEND_ASSET_URL = "https://foreignassistance.gov/assets/228.a1cc6f51a2fa7b799bd1.js"


class ForeignAssistanceApiClient:
    """HTTP client for the ForeignAssistance.gov Data API.

    Configured with exponential-backoff retry on server errors and rate-limit
    responses. All requests use a consistent User-Agent header.
    """

    def __init__(self) -> None:
        self.session = requests.Session()
        retries = Retry(
            total=5,
            backoff_factor=1,
            status_forcelist=[429, 500, 502, 503, 504],
            allowed_methods=["GET"],
        )
        adapter = HTTPAdapter(max_retries=retries)
        self.session.mount("https://", adapter)
        self.session.headers.update({"User-Agent": "the-aid-ledger/1.0"})

    def _get_json(self, endpoint: str, params: dict[str, Any]) -> dict[str, Any]:
        response = self.session.get(
            f"{API_BASE_URL}/{endpoint}.json",
            params=params,
            timeout=120,
        )
        response.raise_for_status()
        return response.json()

    def fetch_paginated(self, endpoint: str, params: dict[str, Any], per_page: int = 1000) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        """Fetch all pages for an endpoint and return (data, first_page_info).

        Iterates until the current page equals total_pages. The page_info from
        the first response is returned as the canonical pagination metadata.
        """
        data: list[dict[str, Any]] = []
        page = 1
        page_info: dict[str, Any] | None = None

        while True:
            response = self._get_json(endpoint, {**params, "per_page": per_page, "page": page})
            if page_info is None:
                page_info = response["page_info"]
            data.extend(response.get("data", []))
            if page >= int(response["page_info"]["total_pages"]):
                break
            page += 1

        if page_info is None:
            raise RuntimeError(f"No page_info returned for endpoint: {endpoint}")

        return data, page_info

    def fetch_complete_data_by_year(self, fiscal_year: int) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        return self.fetch_paginated("complete-data", {"fiscal_year": fiscal_year})

    def fetch_by_country_by_year(self, fiscal_year: int) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        return self.fetch_paginated("by-country", {"fiscal_year": fiscal_year})

    def fetch_frontend_reporting_metadata(self) -> dict[str, Any]:
        """Extract reporting metadata from the frontend JavaScript bundle.

        The ForeignAssistance.gov frontend embeds the status date, latest
        complete fiscal year, and current fiscal year indicator as inline JS
        exports. This method fetches the bundle and extracts those values via
        regex. Returns None for any field whose pattern is not found.
        """
        response = self.session.get(FRONTEND_ASSET_URL, timeout=120)
        response.raise_for_status()
        text = response.text

        latest_complete_match = re.search(r"a\.exports=\{S:(\d{4})\}", text)
        current_fiscal_match = re.search(r"a\.exports=\{T:\[(\d{4})\]\}", text)
        status_date_match = re.search(r'a\.exports=\{_:"([^"]+)"\}', text)

        return {
            "source_asset_url": FRONTEND_ASSET_URL,
            "latest_complete_fiscal_year": int(latest_complete_match.group(1)) if latest_complete_match else None,
            "current_fiscal_year_indicator": int(current_fiscal_match.group(1)) if current_fiscal_match else None,
            "frontend_status_date": status_date_match.group(1) if status_date_match else None,
            "captured_at_utc": datetime.now(timezone.utc).isoformat(),
        }

    def fetch_openapi_snapshot(self) -> dict[str, Any]:
        response = self.session.get(FRONTEND_ASSET_URL, timeout=120)
        response.raise_for_status()
        text = response.text
        match = re.search(r'a\.exports=JSON\.parse\(\'(\{"openapi".*?\})\'\)', text)
        if not match:
            return {}

        escaped = match.group(1)
        raw_json = bytes(escaped, "utf-8").decode("unicode_escape")
        return json.loads(raw_json)

