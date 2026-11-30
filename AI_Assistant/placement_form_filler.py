"""
JARVIS Placement Form Automation Module
=======================================
Autofills Google Forms (placement, internship, job applications) using
the student's local verified profile (D:\\ai\\AI_Assistant\\student_profile.json).

Features:
  1. Universal Google Form Parser: Extracts form schema & entry IDs without browser overhead.
  2. Semantic & Keyword Mapping: Intelligently binds company questions to profile values.
  3. Option Matching: Normalizes and selects the correct radio button or dropdown choice.
  4. Pre-filled Review Mode (Recommended): Generates a 1-click link with all fields populated.
  5. Direct Submit Mode: Posts directly to formResponse via HTTP POST.
"""

from __future__ import annotations

import json
import logging
import os
import re
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

LOGGER = logging.getLogger("JARVIS.FormFiller")
_BASE_DIR = Path(__file__).resolve().parent
PROFILE_PATH = _BASE_DIR / "student_profile.json"


def load_student_profile() -> Dict[str, Any]:
    """Load the student profile from JSON."""
    if not PROFILE_PATH.exists():
        LOGGER.warning("student_profile.json not found at %s", PROFILE_PATH)
        return {}
    try:
        with open(PROFILE_PATH, "r", encoding="utf-8") as f:
            return json.load(f)
    except Exception as e:
        LOGGER.error("Failed to load student profile: %s", e)
        return {}


def save_student_profile(profile: Dict[str, Any]) -> bool:
    """Save updated student profile to JSON."""
    try:
        with open(PROFILE_PATH, "w", encoding="utf-8") as f:
            json.dump(profile, f, indent=2)
        return True
    except Exception as e:
        LOGGER.error("Failed to save student profile: %s", e)
        return False


def normalize_form_url(url: str) -> str:
    """Ensure form URL is in standard /viewform format."""
    clean = url.strip()
    if "/u/1/" in clean:
        clean = clean.replace("/u/1/", "/")
    if "/u/0/" in clean:
        clean = clean.replace("/u/0/", "/")
    if "/formResponse" in clean:
        clean = clean.replace("/formResponse", "/viewform")
    if not clean.endswith("/viewform") and "/viewform?" not in clean:
        if "?" in clean:
            parts = clean.split("?", 1)
            clean = parts[0].rstrip("/") + "/viewform?" + parts[1]
        else:
            clean = clean.rstrip("/") + "/viewform"
    return clean


def parse_google_form(url: str) -> Dict[str, Any]:
    """
    Fetch and parse a Google Form's public schema.
    Returns:
      {
        "form_id": str,
        "title": str,
        "description": str,
        "questions": [
           {
             "title": str,
             "entry_id": str,
             "type": int, # 0=text, 1=paragraph, 2=radio, 3=dropdown, 4=checkbox, 9=date
             "options": [str],
             "required": bool
           }
        ]
      }
    """
    view_url = normalize_form_url(url)
    # Extract form ID
    id_match = re.search(r'/d/e/([a-zA-Z0-9_-]+)/', view_url)
    form_id = id_match.group(1) if id_match else ""

    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
        )
    }
    req = urllib.request.Request(view_url, headers=headers)
    with urllib.request.urlopen(req, timeout=12) as resp:
        html = resp.read().decode("utf-8")

    match = re.search(r'FB_PUBLIC_LOAD_DATA_\s*=\s*(.*?);</script>', html)
    if not match:
        raise ValueError("Could not extract Google Form public schema from page.")

    raw_data = json.loads(match.group(1))
    title = raw_data[1][8] if len(raw_data[1]) > 8 and raw_data[1][8] else (raw_data[1][0] or "Google Form")
    description = raw_data[1][0] or ""

    questions: List[Dict[str, Any]] = []
    raw_questions = raw_data[1][1] or []

    for item in raw_questions:
        q_title = item[1] or ""
        q_type = item[3] if len(item) > 3 else 0
        required = bool(item[4][0][2]) if len(item) > 4 and item[4] and len(item[4][0]) > 2 else False

        entry_id = ""
        options = []
        if len(item) > 4 and item[4] and len(item[4][0]) > 0:
            entry_id = str(item[4][0][0])
            if len(item[4][0]) > 1 and item[4][0][1]:
                options = [opt[0] for opt in item[4][0][1] if opt and opt[0]]

        questions.append({
            "title": q_title,
            "entry_id": entry_id,
            "type": q_type,
            "options": options,
            "required": required
        })

    return {
        "form_id": form_id,
        "title": title,
        "description": description,
        "questions": questions
    }


def _match_choice(options: List[str], target_value: str) -> Optional[str]:
    """Find the best matching option among radio or dropdown choices."""
    if not options or not target_value:
        return None
    tgt = str(target_value).strip().lower()

    # Exact case-insensitive match
    for opt in options:
        if opt.strip().lower() == tgt:
            return opt

    # Substring / abbreviation match (e.g. "CSE" in "CSE", "Computer Science", etc.)
    for opt in options:
        opt_low = opt.strip().lower()
        if tgt in opt_low or opt_low in tgt:
            return opt

    # Special handling for "0" arrears / "None" / "Nil"
    if tgt in ("0", "nil", "none", "zero", "no"):
        for opt in options:
            if opt.strip() in ("0", "Nil", "None", "No", "0 Arrears"):
                return opt

    # Fallback to first option if nothing matches
    return options[0] if options else None


def map_question_to_value(question: Dict[str, Any], profile: Dict[str, Any]) -> Tuple[Optional[str], Optional[Dict[str, str]]]:
    """
    Intelligently maps a form question to a profile field.
    Returns:
      (single_value, date_components_dict_or_None)
    """
    title = (question.get("title") or "").strip()
    low = title.lower()
    q_type = question.get("type", 0)
    options = question.get("options", [])

    # 1. Full Name
    if re.search(r'\b(full\s*name|candidate\s*name|student\s*name|your\s*name)\b', low) or (low == "name"):
        return profile.get("full_name"), None

    # 2. Emails (Checked before ID to prevent "email id" matching "id")
    if re.search(r'\b(college\s*email|official\s*email|institutional\s*email|inst\s*email|edu\s*email)\b', low):
        return profile.get("college_email"), None

    if re.search(r'\b(personal\s*email|alternate\s*email|gmail|private\s*email)\b', low):
        return profile.get("personal_email"), None

    if re.search(r'\b(email|e-mail)\b', low):
        return profile.get("personal_email") or profile.get("college_email"), None

    # 3. Registration / Roll Number / Student ID (excluding email id)
    if re.search(r'\b(reg(?:istration|ister)?(?:\s*(?:no|num|number))?|roll(?:\s*(?:no|num|number))?|usn|register\s*number)\b', low) or (re.search(r'\b(student\s*id|college\s*id)\b', low) and "email" not in low):
        return profile.get("reg_no"), None

    # 4. Department / Branch
    if re.search(r'\b(dept|department|branch|stream|course)\b', low):
        val = profile.get("department", "CSE")
        if options:
            val = _match_choice(options, val)
        return val, None

    # 5. Gender
    if re.search(r'\b(gender|sex)\b', low):
        val = profile.get("gender", "Male")
        if options:
            val = _match_choice(options, val)
        return val, None

    # 6. Date of Birth
    if re.search(r'\b(date\s*of\s*birth|dob|birth\s*date)\b', low) or q_type == 9:
        dob = profile.get("dob", "2006-02-23")
        components = {
            "year": profile.get("dob_year", "2006"),
            "month": profile.get("dob_month", "02"),
            "day": profile.get("dob_day", "23")
        }
        return dob, components

    # 9. Phone / Mobile Number
    if re.search(r'\b(phone\s*(?:no|num|number)?|mobile\s*(?:no|num|number)?|contact\s*(?:no|num|number)?|whatsapp)\b', low):
        return profile.get("phone"), None

    # 10. 10th Percentage / SSLC
    if re.search(r'\b(10th|sslc|tenth|secondary|x\s*(?:th|std|standard|percentage)?)\b', low):
        return profile.get("tenth_percentage", "84"), None

    # 11. 12th / Diploma / HSC
    if re.search(r'\b(12th|hsc|diploma|twelfth|higher\s*secondary|xii\s*(?:th|std|standard|percentage)?)\b', low):
        return profile.get("twelfth_percentage", "74"), None

    # 12. UG CGPA / Current GPA
    if re.search(r'\b(u\.?g\.?\s*cgpa|cgpa|ug\s*gpa|current\s*cgpa|overall\s*cgpa|aggregate)\b', low):
        return profile.get("ug_cgpa", "8.05"), None

    # 13. Arrear Count / Backlogs
    if re.search(r'\b(arrear|backlog|standing\s*arrear|history\s*of\s*arrear)\b', low):
        val = profile.get("arrear_count", "0")
        if options:
            val = _match_choice(options, val)
        return val, None

    # 14. Resume / CV Link
    if re.search(r'\b(resume|cv|curriculum\s*vitae)\b', low):
        return profile.get("resume_link"), None

    # 15. GitHub Link
    if re.search(r'\b(github|git)\b', low):
        return profile.get("github_link"), None

    # 16. LinkedIn Link
    if re.search(r'\b(linkedin)\b', low):
        return profile.get("linkedin_link"), None

    # 17. LeetCode / Coding Platform Profile or Problem Count
    if re.search(r'\b(leetcode|gfg|codeforces|code\s*forces|hackerrank|coding\s*platform)\b', low):
        if re.search(r'\b(count|number|solved|problem)\b', low):
            return profile.get("coding_problem_count", "119"), None
        else:
            return profile.get("leetcode_link"), None

    if re.search(r'\b(problem\s*count|problems\s*solved)\b', low):
        return profile.get("coding_problem_count", "119"), None

    # 18. College Name
    if re.search(r'\b(college\s*name|institution|university)\b', low):
        return profile.get("college_name"), None

    # 19. Graduation Year / Batch
    if re.search(r'\b(batch|graduation\s*year|passing\s*(?:out)?\s*year|yop)\b', low):
        return profile.get("graduation_year", "2027"), None

    return None, None


def build_prefilled_url(form_url: str, questions: List[Dict[str, Any]], profile: Dict[str, Any]) -> Tuple[str, Dict[str, str]]:
    """
    Constructs a Google Form pre-filled URL with all answers populated.
    """
    base_url = normalize_form_url(form_url)
    params: List[Tuple[str, str]] = [("usp", "pp_url")]
    filled_summary: Dict[str, str] = {}

    for q in questions:
        entry_id = q.get("entry_id")
        if not entry_id:
            continue

        val, date_comp = map_question_to_value(q, profile)
        title = q.get("title", entry_id)

        if date_comp:
            # Google Form date fields accept year, month, day components
            params.append((f"entry.{entry_id}_year", date_comp["year"]))
            params.append((f"entry.{entry_id}_month", date_comp["month"]))
            params.append((f"entry.{entry_id}_day", date_comp["day"]))
            params.append((f"entry.{entry_id}", val or f"{date_comp['year']}-{date_comp['month']}-{date_comp['day']}"))
            filled_summary[title] = val or f"{date_comp['year']}-{date_comp['month']}-{date_comp['day']}"
        elif val is not None:
            params.append((f"entry.{entry_id}", str(val)))
            filled_summary[title] = str(val)

    query_str = urllib.parse.urlencode(params)
    separator = "&" if "?" in base_url else "?"
    prefilled_url = f"{base_url}{separator}{query_str}"
    return prefilled_url, filled_summary


def submit_form(form_url: str, questions: List[Dict[str, Any]], profile: Dict[str, Any]) -> Tuple[bool, str, Dict[str, str]]:
    """
    Directly submits the Google Form via HTTP POST to formResponse.
    """
    base_url = normalize_form_url(form_url)
    submit_url = base_url.replace("/viewform", "/formResponse")

    post_fields: Dict[str, str] = {}
    filled_summary: Dict[str, str] = {}

    for q in questions:
        entry_id = q.get("entry_id")
        if not entry_id:
            continue

        val, date_comp = map_question_to_value(q, profile)
        title = q.get("title", entry_id)

        if date_comp:
            post_fields[f"entry.{entry_id}_year"] = date_comp["year"]
            post_fields[f"entry.{entry_id}_month"] = date_comp["month"]
            post_fields[f"entry.{entry_id}_day"] = date_comp["day"]
            post_fields[f"entry.{entry_id}"] = val or f"{date_comp['year']}-{date_comp['month']}-{date_comp['day']}"
            filled_summary[title] = val or f"{date_comp['year']}-{date_comp['month']}-{date_comp['day']}"
        elif val is not None:
            post_fields[f"entry.{entry_id}"] = str(val)
            filled_summary[title] = str(val)

    data = urllib.parse.urlencode(post_fields).encode("utf-8")
    headers = {
        "User-Agent": (
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
        ),
        "Content-Type": "application/x-www-form-urlencoded"
    }

    req = urllib.request.Request(submit_url, data=data, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            code = resp.getcode()
            if code in (200, 302):
                return True, f"Form successfully submitted (HTTP {code}).", filled_summary
            return False, f"Unexpected response code: {code}", filled_summary
    except Exception as e:
        return False, f"Submission error: {e}", filled_summary


def autofill_placement_form(form_url: str, auto_submit: bool = False) -> Dict[str, Any]:
    """
    High-level entry point:
    Inspects any Google Form URL, loads student profile, and either generates
    a pre-filled link or submits it directly.
    """
    profile = load_student_profile()
    if not profile:
        return {
            "success": False,
            "error": "Student profile not found. Please create student_profile.json first."
        }

    form_data = parse_google_form(form_url)
    questions = form_data["questions"]
    prefilled_url, filled_summary = build_prefilled_url(form_url, questions, profile)

    result = {
        "success": True,
        "form_title": form_data["title"],
        "form_id": form_data["form_id"],
        "total_questions": len(questions),
        "filled_count": len(filled_summary),
        "prefilled_url": prefilled_url,
        "filled_fields": filled_summary
    }

    if auto_submit:
        ok, msg, _ = submit_form(form_url, questions, profile)
        result["submitted"] = ok
        result["submit_message"] = msg

    return result
