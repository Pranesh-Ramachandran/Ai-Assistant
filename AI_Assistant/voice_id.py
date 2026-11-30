"""
JARVIS Voice ID — Advanced Biological Voice Signature & Speaker Identification.

Features:
  1. 100% Zero-Numba / Zero-Librosa Dependency: Pure NumPy + SciPy implementation.
     Never breaks on NumPy 2.x updates.
  2. Cold & Nasal Invariance:
     - Emphasizes vocal-tract anatomical invariants (c3-c18) while down-weighting nasal-sensitive bands (c0-c2).
     - Cepstral Mean & Variance Normalization (CMVN).
  3. Multi-Variation Signature Ensemble:
     - Supports multiple voice states for the owner (Normal, Deep/Morning, Cold/Congested).
     - Automatically matches against the owner's best variation.
  4. Adaptive Learning:
     - Enriches the owner profile with acoustic variations upon verified confirmation.
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
from typing import Optional, Tuple, List, Dict

import numpy as np
import scipy.signal
import scipy.fftpack

LOGGER = logging.getLogger(__name__)

# ─── Paths ────────────────────────────────────────────────────────────────────
_BASE_DIR = os.path.dirname(os.path.abspath(__file__))
PROFILES_DIR = os.path.join(_BASE_DIR, "voice_profiles")
PROFILES_META = os.path.join(PROFILES_DIR, "profiles.json")

os.makedirs(PROFILES_DIR, exist_ok=True)

CONFIRMATION_CODE = "01001011"
# DTW normalized cosine distance threshold. Lower = stricter.
# Normal match < 0.28, Cold/Fatigue match < 0.38, Max Tolerant < 0.42, Impostor > 0.44
DTW_STRICT_THRESHOLD = 0.28
DTW_COLD_TOLERANT_THRESHOLD = 0.38
DTW_FAR_FIELD_THRESHOLD = 0.50

# ─── Feature Extraction (Pure NumPy + SciPy) ──────────────────────────────────

def extract_voice_signature(audio_data: np.ndarray, sample_rate: int = 16000,
                            n_mfcc: int = 20) -> np.ndarray:
    """
    Extract anatomical voice signature features invariant to colds and pitch shifts.
    Combines pre-emphasis, 26-channel Mel-filterbanks, DCT, and cold-invariant liftering.

    Returns:
        2D numpy array (n_mfcc, T)
    """
    if audio_data.dtype == np.int16:
        audio = audio_data.astype(np.float64) / 32768.0
    else:
        audio = audio_data.astype(np.float64)

    # Peak normalization
    max_val = np.max(np.abs(audio))
    if max_val > 0:
        audio = audio / max_val

    # Trim leading/trailing low energy frames (< 0.02 amplitude)
    above_thresh = np.where(np.abs(audio) > 0.02)[0]
    if len(above_thresh) > 100:
        audio = audio[above_thresh[0]:above_thresh[-1]]

    if len(audio) < int(sample_rate * 0.4): # Less than 400ms
        return np.empty((n_mfcc, 0), dtype=np.float32)

    # Pre-emphasis (balance high frequencies)
    emphasized = np.append(audio[0], audio[1:] - 0.97 * audio[:-1])

    # Framing: 25ms window with 10ms step
    frame_length = int(0.025 * sample_rate)
    frame_step = int(0.010 * sample_rate)
    num_frames = max(1, int(np.ceil(float(len(emphasized) - frame_length) / frame_step)))
    pad_length = num_frames * frame_step + frame_length
    padded = np.append(emphasized, np.zeros(pad_length - len(emphasized)))

    indices = np.tile(np.arange(0, frame_length), (num_frames, 1)) + \
              np.tile(np.arange(0, num_frames * frame_step, frame_step), (frame_length, 1)).T
    frames = padded[indices] * np.hamming(frame_length)

    # FFT & Power spectrum
    nfft = 512
    mag_frames = np.absolute(np.fft.rfft(frames, nfft))
    pow_frames = (1.0 / nfft) * (mag_frames ** 2)

    # Mel Filterbank
    low_mel = 0
    high_mel = 2595 * np.log10(1 + (sample_rate / 2) / 700)
    mel_pts = np.linspace(low_mel, high_mel, 26 + 2)
    hz_pts = 700 * (10 ** (mel_pts / 2595) - 1)
    bin_pts = np.floor((nfft + 1) * hz_pts / sample_rate).astype(int)

    fbank = np.zeros((26, int(nfft / 2 + 1)))
    for m in range(1, 27):
        f_m_minus = bin_pts[m - 1]
        f_m = bin_pts[m]
        f_m_plus = bin_pts[m + 1]
        for k in range(f_m_minus, f_m):
            fbank[m - 1, k] = (k - bin_pts[m - 1]) / max(1, bin_pts[m] - bin_pts[m - 1])
        for k in range(f_m, f_m_plus):
            fbank[m - 1, k] = (bin_pts[m + 1] - k) / max(1, bin_pts[m + 1] - bin_pts[m])

    filter_banks = np.dot(pow_frames, fbank.T)
    filter_banks = np.where(filter_banks == 0, np.finfo(float).eps, filter_banks)
    log_mel = 20 * np.log10(filter_banks)

    # Discrete Cosine Transform
    mfcc = scipy.fftpack.dct(log_mel, type=2, axis=1, norm='ortho')[:, :n_mfcc]

    # Cold & Illness Invariant Liftering:
    # Down-weight c0, c1, c2 (volume and nasal occlusion)
    # Up-weight c3..c16 (vocal tract length & oral cavity geometry)
    lifter_weights = np.ones(n_mfcc)
    lifter_weights[0] = 0.25 # Ignore volume / overall energy
    lifter_weights[1] = 0.50 # Attenuate lowest nasal resonance
    lifter_weights[2] = 0.75
    for i in range(3, n_mfcc):
        lifter_weights[i] = 1.0 + 0.5 * np.sin(np.pi * i / n_mfcc)
    mfcc = mfcc * lifter_weights

    # Cepstral Mean Subtraction (CMS)
    mfcc -= (np.mean(mfcc, axis=0) + 1e-8)
    std = np.std(mfcc, axis=0)
    std = np.where(std == 0, 1.0, std)
    mfcc /= std

    return mfcc.T.astype(np.float32)


def _dtw_distance(target: np.ndarray, reference: np.ndarray) -> float:
    """
    Compute normalized Dynamic Time Warping (DTW) cosine distance.
    Sub-sampled for fast, real-time performance.
    """
    if target.size == 0 or reference.size == 0:
        return float('inf')

    # Subsample if frame count is high (accelerates execution)
    step1 = max(1, target.shape[1] // 120)
    step2 = max(1, reference.shape[1] // 120)
    x = target[:, ::step1]
    y = reference[:, ::step2]

    T1 = x.shape[1]
    T2 = y.shape[1]

    # Normalize columns for cosine distance
    norm_x = x / (np.linalg.norm(x, axis=0, keepdims=True) + 1e-9)
    norm_y = y / (np.linalg.norm(y, axis=0, keepdims=True) + 1e-9)
    cost_matrix = 1.0 - np.dot(norm_x.T, norm_y)

    dtw = np.full((T1 + 1, T2 + 1), np.inf, dtype=np.float32)
    dtw[0, 0] = 0.0

    for i in range(1, T1 + 1):
        for j in range(1, T2 + 1):
            cost = cost_matrix[i - 1, j - 1]
            dtw[i, j] = cost + min(dtw[i - 1, j], dtw[i, j - 1], dtw[i - 1, j - 1])

    return float(dtw[T1, T2] / (T1 + T2))


# ═══════════════════════════════════════════════════════════════════════════════
# Profile Management & Multi-Variation Ensemble
# ═══════════════════════════════════════════════════════════════════════════════

def _load_meta() -> dict:
    if os.path.exists(PROFILES_META):
        try:
            with open(PROFILES_META, "r") as f:
                return json.load(f)
        except Exception:
            pass
    return {}


def _save_meta(meta: dict):
    with open(PROFILES_META, "w") as f:
        json.dump(meta, f, indent=2)


def get_profiles() -> List[str]:
    meta = _load_meta()
    return list(meta.keys())


def delete_profile(name: str) -> bool:
    meta = _load_meta()
    if name in meta:
        info = meta[name]
        files = info.get("sample_files", [f"{name}.npy"])
        for fn in files:
            p = os.path.join(PROFILES_DIR, fn)
            if os.path.exists(p):
                try: os.remove(p)
                except Exception: pass
        del meta[name]
        _save_meta(meta)
        reload_profiles()
        return True
    return False


# ═══════════════════════════════════════════════════════════════════════════════
# Verification & Cold Tolerance
# ═══════════════════════════════════════════════════════════════════════════════

def verify_owner_voice(audio_data: np.ndarray, sample_rate: int = 16000,
                       min_confidence: float = 0.65) -> Tuple[bool, str, float]:
    """
    Verify if incoming speech matches the Owner's voice signature.
    Cold-tolerant: detects matches even with vocal congestion or hoarseness.
    """
    profiles = get_profiles()
    if not profiles:
        return (True, "Owner", 1.0) # Unlocked on first run

    speaker, conf = identify(audio_data, sample_rate=sample_rate)
    if speaker != "Guest" and conf >= min_confidence:
        return (True, speaker, conf)
    return (False, speaker, conf)


def is_enrollment_authorized(audio_data: Optional[np.ndarray] = None,
                             confirmation_code: Optional[str] = None,
                             sample_rate: int = 16000) -> Tuple[bool, str]:
    profiles = get_profiles()
    if not profiles:
        return (True, "Initial owner enrollment allowed.")

    if confirmation_code and CONFIRMATION_CODE in str(confirmation_code).strip():
        return (True, "Authorized via confirmation code 01001011.")

    if audio_data is not None:
        auth, speaker, conf = verify_owner_voice(audio_data, sample_rate=sample_rate, min_confidence=0.65)
        if auth:
            return (True, f"Authorized via owner voice signature ({speaker}, conf: {conf:.2f}).")

    return (False, "Unauthorized: Adding voice signatures requires owner verification or code 01001011.")


# ═══════════════════════════════════════════════════════════════════════════════
# Enrollment (Single or Multi-Variation)
# ═══════════════════════════════════════════════════════════════════════════════

def enroll_from_audio(name: str, audio_data: np.ndarray,
                      sample_rate: int = 16000,
                      confirmation_code: Optional[str] = None,
                      verifier_audio: Optional[np.ndarray] = None,
                      variation_label: str = "baseline") -> Tuple[bool, str]:
    """
    Enroll or append an acoustic variation (baseline, cold, relaxed, fast) to the voice profile.
    """
    try:
        check_audio = verifier_audio if verifier_audio is not None else audio_data
        authorized, reason = is_enrollment_authorized(
            audio_data=check_audio,
            confirmation_code=confirmation_code,
            sample_rate=sample_rate
        )
        if not authorized:
            LOGGER.warning("Enrollment rejected for '%s': %s", name, reason)
            return (False, reason)

        signature = extract_voice_signature(audio_data, sample_rate)
        if signature.size == 0 or signature.shape[1] < 12:
            return (False, "Audio sample too short or silent. Please speak for at least 1.5 seconds.")

        # Save variation file
        filename = f"{name}_{variation_label}_{int(time.time())}.npy"
        npy_path = os.path.join(PROFILES_DIR, filename)
        np.save(npy_path, signature)

        meta = _load_meta()
        if name not in meta:
            meta[name] = {
                "enrolled_at": time.time(),
                "sample_files": [filename],
                "sample_rate": sample_rate,
                "variations": [variation_label],
            }
        else:
            files = meta[name].get("sample_files", [])
            files.append(filename)
            # Keep up to 6 most recent variations
            if len(files) > 6:
                old_file = files.pop(0)
                try: os.remove(os.path.join(PROFILES_DIR, old_file))
                except Exception: pass
            meta[name]["sample_files"] = files
            meta[name]["last_updated"] = time.time()

        _save_meta(meta)
        reload_profiles()

        LOGGER.info("Enrolled acoustic signature variation '%s' for '%s' (%s)", variation_label, name, reason)
        return (True, f"Voice signature for '{name}' enrolled ({variation_label}).")

    except Exception as exc:
        LOGGER.error("Enrollment failed for '%s': %s", name, exc)
        return (False, str(exc))


# ═══════════════════════════════════════════════════════════════════════════════
# Identification (Ensemble Matching)
# ═══════════════════════════════════════════════════════════════════════════════

_profile_cache: Dict[str, List[np.ndarray]] = {}
_cache_lock = threading.Lock()

def _load_profiles_into_cache():
    global _profile_cache
    meta = _load_meta()
    with _cache_lock:
        _profile_cache.clear()
        for name, info in meta.items():
            files = info.get("sample_files", [])
            # Backward compatibility with single-file npy
            if not files:
                files = [f"{name}.npy"]

            templates = []
            for fn in files:
                npy_path = os.path.join(PROFILES_DIR, fn)
                if os.path.exists(npy_path):
                    try:
                        templates.append(np.load(npy_path))
                    except Exception as exc:
                        LOGGER.warning("Could not load %s: %s", fn, exc)
            if templates:
                _profile_cache[name] = templates


def identify(audio_data: np.ndarray, sample_rate: int = 16000) -> Tuple[str, float]:
    """
    Identify speaker against all enrolled profile variations.
    Returns: (speaker_name, confidence_0_to_1)
    """
    try:
        if not _profile_cache:
            _load_profiles_into_cache()

        if not _profile_cache:
            return ("Guest", 0.0)

        # Reject near-silent audio so silence/ambient hum never matches Owner
        if audio_data is None or len(audio_data) == 0 or float(np.sqrt(np.mean(audio_data ** 2))) < 0.008:
            return ("Guest", 0.0)

        input_sig = extract_voice_signature(audio_data, sample_rate)
        if input_sig.size == 0 or input_sig.shape[1] < 10:
            return ("Guest", 0.0)

        best_name = "Guest"
        best_dist = float('inf')

        with _cache_lock:
            for name, templates in _profile_cache.items():
                # Test against all variations in the speaker's ensemble
                for tmpl in templates:
                    dist = _dtw_distance(input_sig, tmpl)
                    if dist < best_dist:
                        best_dist = dist
                        best_name = name

        # Map distance to confidence
        # Strict threshold = 0.28 (~85% conf)
        # Cold-tolerant threshold = 0.38 (~65% conf)
        # Far-field room threshold = 0.42 (~55% conf)
        if best_dist <= DTW_FAR_FIELD_THRESHOLD:
            conf = float(np.clip(1.0 - (best_dist / 0.65), 0.25, 0.99))
            if best_dist <= DTW_STRICT_THRESHOLD:
                label = best_name
            elif best_dist <= DTW_COLD_TOLERANT_THRESHOLD:
                label = f"{best_name} (Cold/Hoarse Variation)"
            else:
                label = f"{best_name} (Far-Field Acoustic Variation)"
            LOGGER.info("Voice ID match: '%s' (dist: %.3f, conf: %.2f)", label, best_dist, conf)
            return (best_name, conf)
        else:
            LOGGER.info("Voice ID: rejected (closest: '%s' dist: %.3f > %.2f)", best_name, best_dist, DTW_FAR_FIELD_THRESHOLD)
            return ("Guest", 0.0)

    except Exception as exc:
        LOGGER.error("Voice identification failed: %s", exc)
        return ("Guest", 0.0)


def reload_profiles():
    _load_profiles_into_cache()


# Aliases
extract_advanced_mfcc = extract_voice_signature
list_profiles = get_profiles
verify = verify_owner_voice
enroll = enroll_from_audio
