"""
ForeignAssistance.gov API client.

Provides a requests-based client with automatic retry/backoff for fetching:
  - complete-data endpoint: transaction-level records, paginated
  - by-country endpoint: official aggregate totals by country, used for validation
  - site_updated_date.json: website status date (last-updated date string)

The API base URL is https://foreignassistance.gov/api/data-api. The data API
endpoints return JSON with a `data` array and a `page_info` object. The client
handles pagination transparently and collects all pages before returning.
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry


API_BASE_URL = "https://foreignassistance.gov/api/data-api"
SITE_UPDATED_DATE_URL = "https://foreignassistance.gov/static/site_updated_date.json"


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
        """Retrieve site status metadata from the ForeignAssistance.gov JSON endpoint.

        The website exposes its last-updated date at /static/site_updated_date.json.
        This replaced parsing a fingerprinted JavaScript bundle, which became
        obsolete when the site's asset filenames were updated.

        Note: the latest_complete_fiscal_year and current_fiscal_year_indicator
        fields are no longer available from any confirmed authoritative source on
        the current website; they are returned as None.
        """
        response = self.session.get(SITE_UPDATED_DATE_URL, timeout=30)
        response.raise_for_status()
        data = response.json()

        return {
            "source_url": SITE_UPDATED_DATE_URL,
            "frontend_status_date": data.get("lastUpdated"),
            "latest_complete_fiscal_year": None,
            "current_fiscal_year_indicator": None,
            "captured_at_utc": datetime.now(timezone.utc).isoformat(),
        }

