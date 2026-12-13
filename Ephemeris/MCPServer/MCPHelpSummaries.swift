import Foundation

/// One-paragraph summaries for the `get_help_topic` MCP tool, keyed by `HelpTopic`
/// raw value. Titles come from `HelpTopic.displayTitle`; the text mirrors the stdio
/// helper's `HelpCatalog` so both transports answer the same way.
nonisolated enum MCPHelpSummaries {
    static let byTopicID: [String: String] = [
        "reading-the-guide-log": "What each axis on the time-series chart represents, what 'included' vs 'excluded' frames mean, and how to navigate sessions inside a single log.",
        "pixel-scale-and-resolution": "How focal length, pixel size, binning, and any reducer combine into arcsec/px. The number that tells you whether guide RMS is hiding under your image sampling or showing up in your stars.",
        "image-scale-ratio": "Why a 0.5″ guide RMS produces round stars on a 1.5″/px setup and slightly elongated stars on a 0.4″/px setup. The 'image-scale ratio' rule of thumb.",
        "what-the-guide-log-cant-tell-you": "Seeing vs equipment. Flexure between the guider and the imager. Thermal cooldown of the OTA. Sub-quality you'd see by eye but never appear in PHD2's data.",
        "differential-flexure": "The classic 'great guide RMS, trailed subs' signature. How OAG vs guidescope shifts the question, what to test, what helps.",
        "polar-alignment-fundamentals": "Why polar alignment matters for unguided drift and for Dec polarity skew. Practical thresholds for sub-frame requirements and the trade-off with field rotation.",
        "calibration-orthogonality": "Why the angle between PHD2's measured RA and Dec legs should be near 90°, what large orthogonality errors imply about the mount/setup, and when to recalibrate.",
        "calibration-staleness": "How often calibration genuinely needs to be redone. Mount/encoder type vs gear-mount differences. When the Calibration Assistant is worth the extra five minutes.",
        "guiding-assistant": "What GA measures, how to read its recommendations, why PHD2's measured min-move beats heuristic guesses, and how to run it well at the start of a session.",
        "calibration-troubleshooting": "PHD2's four named calibration sanity alerts (Too Few Steps, Orthogonality, Questionable Rates, Inconsistent Results) and what each one is actually telling you.",
        "guide-algorithms": "Hysteresis vs ResistSwitch vs LowPass2 vs PredictivePEC. PHD2's documented recommendation per mount class, and when deviating from defaults is sensible.",
        "aggressiveness-and-min-move": "The three knobs that shape PHD2's response to seeing-induced motion. Why min-move from the Guiding Assistant beats min-move you guessed at.",
        "max-duration-limits": "What PHD2's max-pulse setting protects you from (runaway corrections) and what saturating it costs you (missed real motion). When to widen the cap and when not to.",
        "backlash-and-uni-directional": "Why backlash compensation works on some mounts and fails on others. When uni-directional Dec guiding is the right answer.",
        "common-patterns": "Oscillation, drift, settling overshoot, periodic worm signatures — what they look like in PHD2's chart, and what they typically mean.",
        "optical-train-health": "Tilt, collimation, focus, dew, mirror flop. How each one shows up in star shape rather than guide RMS, and how to test for it without guessing.",
        "pre-flight-checklist": "What to verify before you start imaging: cooldown, focus, polar alignment, calibration age, GA freshness. The five-minute test that prevents most lost nights.",
        "asking-for-help-well": "What information to gather, what the guide log alone can answer, and what's worth asking the community vs working through alone. Includes the forum-export workflow.",
        "variable-exposure-delays": "What VED does, why encoder-based premium mounts specifically benefit, and how to configure it in PHD2's Brain → Camera tab.",
        "multi-star-guiding": "How multi-star mode averages across guide stars to suppress single-star seeing noise. Why the design doc recommends it as the default for most setups.",
        "seeing-vs-equipment": "Three-guard rule: star-mass coefficient of variation, altitude/airmass, and absolute RMS together. Why one signal in isolation can't separate the two.",
    ]
}
