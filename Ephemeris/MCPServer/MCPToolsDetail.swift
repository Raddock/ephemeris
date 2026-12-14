import Foundation
import SwiftData

/// The per-entity tools: single-record lookups plus sessions, annotations,
/// Guiding Assistant runs, target clusters, and help topics.
///
/// These used to exist only in the stdio helper. They live here too so that a
/// client connected over the shared local HTTP endpoint (Claude Code, the ChatGPT
/// desktop app, Codex) sees the same catalog the helper offers. Field names match
/// the helper's (`tools/ephemeris-mcp/Sources/EphemerisMCP/Tools.swift`) exactly.
extension MCPTools {

    // MARK: - Argument helpers

    /// A UUID argument is one of three things, and "supplied but unparseable"
    /// must never be treated as "not supplied": that would turn a scoped query
    /// into an unscoped one and return the whole library as if it were filtered.
    enum UUIDArgument {
        case absent
        case invalid
        case value(UUID)
    }

    static func uuidArgument(_ args: [String: MCPJSONValue], _ key: String) -> UUIDArgument {
        // A missing key or an explicit null means "no filter". Anything else that
        // is not a UUID string (a number, an object) is a mistake to report.
        guard let value = args[key] else { return .absent }
        if case .null = value { return .absent }
        guard let raw = value.stringValue, let uuid = UUID(uuidString: raw) else { return .invalid }
        return .value(uuid)
    }

    private static func invalidID(_ key: String) -> MCPJSONValue {
        .object(["error": .string("invalid \(key): expected a UUID")])
    }

    private static func number(_ value: Double?) -> MCPJSONValue {
        value.map { .number($0) } ?? .null
    }

    // MARK: - Shared record shapes

    static func rigObject(_ r: RigProfileEntity) -> MCPJSONValue {
        let scale = ImagingScale.compute(
            focalLengthMm: r.imagingFocalLengthMm,
            pixelSizeMicrons: r.imagingPixelSizeMicrons,
            binning: r.imagingBinning,
            reducerFactor: r.reducerFactor
        )
        let mountClass = MountClass(rawValue: r.mountClassRaw) ?? .standardGearMount
        return .object([
            "id": .string(r.id.uuidString),
            "name": .string(r.currentName),
            "mount_class": .string(r.mountClassRaw),
            "mount_class_display": .string(mountClass.displayName),
            "has_high_precision_encoders": .bool(r.hasHighPrecisionEncoders),
            "imaging_focal_length_mm": .number(r.imagingFocalLengthMm),
            "imaging_pixel_size_microns": .number(r.imagingPixelSizeMicrons),
            "imaging_binning": .integer(r.imagingBinning),
            "reducer_factor": number(r.reducerFactor),
            "imaging_configured": .bool(scale > 0),
            "imaging_pixel_scale_arcsec_per_px": .number(scale),
            "mount_model": r.mountModel.map { .string($0) } ?? .null,
            "notes": r.notes.map { .string($0) } ?? .null,
        ])
    }

    static func nightObject(_ n: NightRecordEntity, iso: ISO8601DateFormatter) -> MCPJSONValue {
        .object([
            "id": .string(n.id.uuidString),
            "rig_id": .string(n.rigProfile?.id.uuidString ?? ""),
            "night_date": .string(iso.string(from: n.nightDate)),
            "sessions_count": .integer(n.sessionsCount),
            "total_integration_minutes": .number(n.totalIntegrationMinutes),
            "night_rms_arcsec": .number(n.medianRMSArcsec),
            "best_session_rms_arcsec": .number(n.bestSessionRMSArcsec),
            "worst_session_rms_arcsec": .number(n.worstSessionRMSArcsec),
            "source_file_path": .string(n.sourceFilePath),
            "catalog_identifier": n.catalogIdentifier.map { .string($0) } ?? .null,
            "catalog_common_name": n.catalogCommonName.map { .string($0) } ?? .null,
            "median_ra_hours": number(n.medianRAHours),
            "median_dec_degrees": number(n.medianDecDegrees),
            "galactic_latitude_deg": number(n.galacticLatitudeDeg),
            "sub_quality": n.subQualityRaw.map { .string($0) } ?? .null,
        ])
    }

    static func observationObject(_ o: ObservationEntity, iso: ISO8601DateFormatter) -> MCPJSONValue {
        .object([
            "id": .string(o.id.uuidString),
            "night_id": o.nightRecord.map { .string($0.id.uuidString) } ?? .null,
            "title": .string(o.title),
            "summary": .string(o.summary),
            "suggested_response": .string(o.suggestedResponse),
            "session_started_at": o.sessionStartedAt.map { .string(iso.string(from: $0)) } ?? .null,
            "category": .string(categoryName(o.categoryRaw)),
            "severity": .string(severityName(o.severityRaw)),
            "source_authority": .string(o.sourceAuthorityRaw),
            "confidence": .string(o.confidenceRaw),
            "generated_at": .string(iso.string(from: o.generatedAt)),
        ])
    }

    private static func idSchema(_ key: String, _ description: String) -> MCPJSONValue {
        .object([
            "type": .string("object"),
            "properties": .object([
                key: .object(["type": .string("string"), "description": .string(description)]),
            ]),
            "required": .array([.string(key)]),
        ])
    }

    private static func filterSchema(night: Bool, defaultLimit: Int) -> MCPJSONValue {
        var properties: [String: MCPJSONValue] = [
            "rig_id": .object(["type": .string("string"), "description": .string("Filter to a rig by UUID")]),
            "limit": .object(["type": .string("integer"), "description": .string("Max rows (default \(defaultLimit))")]),
        ]
        if night {
            properties["night_id"] = .object(["type": .string("string"), "description": .string("Filter to one night by UUID")])
        }
        return .object(["type": .string("object"), "properties": .object(properties)])
    }

    // MARK: - get_rig

    static let getRig = MCPTool(
        name: "get_rig",
        description: "Fetch a single rig profile by UUID with the same fields as list_rigs. Use when you already have a rig_id (for example from list_nights) and want the rig's hardware context without re-listing everything.",
        inputSchema: idSchema("rig_id", "UUID of the rig"),
        invoke: { args, container in
            guard case .value(let uuid) = uuidArgument(args, "rig_id") else {
                return .object(["error": .string("missing or invalid rig_id")])
            }
            let context = ModelContext(container)
            let found = (try? context.fetch(FetchDescriptor<RigProfileEntity>(
                predicate: #Predicate { $0.id == uuid }
            )))?.first
            guard let rig = found else { return .object(["error": .string("rig not found")]) }
            return rigObject(rig)
        }
    )

    // MARK: - get_night

    static let getNight = MCPTool(
        name: "get_night",
        description: "Fetch a single night by UUID with pointing context, sub-quality rating, and catalog match (when within tolerance). Use after list_nights to drill in.",
        inputSchema: idSchema("night_id", "UUID of the night"),
        invoke: { args, container in
            guard case .value(let uuid) = uuidArgument(args, "night_id") else {
                return .object(["error": .string("missing or invalid night_id")])
            }
            let context = ModelContext(container)
            let found = (try? context.fetch(FetchDescriptor<NightRecordEntity>(
                predicate: #Predicate { $0.id == uuid }
            )))?.first
            guard let night = found else { return .object(["error": .string("night not found")]) }
            return nightObject(night, iso: ISO8601DateFormatter())
        }
    )

    // MARK: - get_observation

    static let getObservation = MCPTool(
        name: "get_observation",
        description: "Fetch a single observation by UUID. Same fields as list_observations, including source_authority.",
        inputSchema: idSchema("observation_id", "UUID of the observation"),
        invoke: { args, container in
            guard case .value(let uuid) = uuidArgument(args, "observation_id") else {
                return .object(["error": .string("missing or invalid observation_id")])
            }
            let context = ModelContext(container)
            let found = (try? context.fetch(FetchDescriptor<ObservationEntity>(
                predicate: #Predicate { $0.id == uuid }
            )))?.first
            guard let observation = found else { return .object(["error": .string("observation not found")]) }
            return observationObject(observation, iso: ISO8601DateFormatter())
        }
    )

    // MARK: - list_sessions

    static let listSessions = MCPTool(
        name: "list_sessions",
        description: "List per-session detail within a night (or across a rig), oldest first. One row per PHD2 guide session: started_at, duration_sec, rms_total_arcsec (with RA and Dec breakdown), peak excursions, drift (arcsec/min), polar-align error, included and excluded frame counts, plus header-derived pointing context: ra_hours, dec_degrees, hour_angle_hours, altitude_degrees, azimuth_degrees, pier_side, hfd_pixels, exposure_ms, multi_star_enabled. Pass night_id to drill into one night, or rig_id to scan a rig's sessions. Useful for time-of-night and pointing questions that per-night rollups can't answer (cooldown, after a meridian flip, altitude against RMS).",
        inputSchema: filterSchema(night: true, defaultLimit: 1000),
        invoke: { args, container in
            let nightArg = uuidArgument(args, "night_id")
            let rigArg = uuidArgument(args, "rig_id")
            if case .invalid = nightArg { return invalidID("night_id") }
            if case .invalid = rigArg { return invalidID("rig_id") }
            let limit = max(0, args["limit"]?.intValue ?? 1_000)

            var descriptor = FetchDescriptor<SessionRecordEntity>(sortBy: [SortDescriptor(\.startedAt)])
            var rigFilter: UUID?
            switch (nightArg, rigArg) {
            case (.value(let night), let rig):
                descriptor.predicate = #Predicate { $0.nightRecord?.id == night }
                if case .value(let uuid) = rig { rigFilter = uuid }
            case (_, .value(let rig)):
                descriptor.predicate = #Predicate { $0.rigProfileId == rig }
            default:
                break
            }
            // A night holds a handful of sessions, so the rig check on a
            // night-scoped fetch runs in memory; otherwise the store applies the cap.
            if rigFilter == nil { descriptor.fetchLimit = limit }
            let context = ModelContext(container)
            var sessions = (try? context.fetch(descriptor)) ?? []
            if let rigFilter {
                sessions = Array(sessions.filter { $0.rigProfileId == rigFilter }.prefix(limit))
            }

            let iso = ISO8601DateFormatter()
            return .array(sessions.map { s in
                .object([
                    "id": .string(s.id.uuidString),
                    "night_id": .string(s.nightRecord?.id.uuidString ?? ""),
                    "session_index": .integer(s.sessionIndex),
                    "started_at": s.startedAt.map { .string(iso.string(from: $0)) } ?? .null,
                    "duration_sec": .number(s.durationSec),
                    "rms_total_arcsec": .number(s.rmsTotalArcsec),
                    "rms_ra_arcsec": .number(s.rmsRAArcsec),
                    "rms_dec_arcsec": .number(s.rmsDecArcsec),
                    "peak_ra_arcsec": .number(s.peakRAArcsec),
                    "peak_dec_arcsec": .number(s.peakDecArcsec),
                    "drift_ra_arcsec_per_min": .number(s.driftRAArcsecPerMin),
                    "drift_dec_arcsec_per_min": .number(s.driftDecArcsecPerMin),
                    "polar_align_error_arcmin": .number(s.polarAlignErrorArcmin),
                    "included_frames": .integer(s.includedFrames),
                    "excluded_frames": .integer(s.excludedFrames),
                    "pixel_scale_arcsec_per_px": .number(s.pixelScale),
                    "multi_star_enabled": .bool(s.multiStarEnabled),
                    "ra_hours": number(s.raHours),
                    "dec_degrees": number(s.decDegrees),
                    "hour_angle_hours": number(s.hourAngleHours),
                    "altitude_degrees": number(s.altitudeDegrees),
                    "azimuth_degrees": number(s.azimuthDegrees),
                    "pier_side": s.pierSide.map { .string($0) } ?? .null,
                    "hfd_pixels": number(s.hfdPixels),
                    "exposure_ms": s.exposureMs.map { .integer($0) } ?? .null,
                ])
            })
        }
    )

    // MARK: - list_annotations

    static let listAnnotations = MCPTool(
        name: "list_annotations",
        description: "List the annotations the user recorded: equipment changes, calibration events, software updates, environment notes. The recommender uses them to line step-changes in trend data up with what changed on the rig. Filter by rig_id or night_id. Most recent first.",
        inputSchema: filterSchema(night: true, defaultLimit: 200),
        invoke: { args, container in
            let nightArg = uuidArgument(args, "night_id")
            let rigArg = uuidArgument(args, "rig_id")
            if case .invalid = nightArg { return invalidID("night_id") }
            if case .invalid = rigArg { return invalidID("rig_id") }
            let limit = max(0, args["limit"]?.intValue ?? 200)

            var descriptor = FetchDescriptor<AnnotationEntity>(
                sortBy: [SortDescriptor(\.eventDate, order: .reverse)]
            )
            var rigFilter: UUID?
            switch (nightArg, rigArg) {
            case (.value(let night), let rig):
                descriptor.predicate = #Predicate { $0.nightRecord?.id == night }
                if case .value(let uuid) = rig { rigFilter = uuid }
            case (_, .value(let rig)):
                descriptor.predicate = #Predicate { $0.rigProfileId == rig }
            default:
                break
            }
            if rigFilter == nil { descriptor.fetchLimit = limit }
            let context = ModelContext(container)
            var annotations = (try? context.fetch(descriptor)) ?? []
            if let rigFilter {
                annotations = Array(annotations.filter { $0.rigProfileId == rigFilter }.prefix(limit))
            }

            let iso = ISO8601DateFormatter()
            return .array(annotations.map { a in
                let categories = (try? JSONDecoder().decode([String].self, from: a.categoriesData)) ?? []
                return .object([
                    "id": .string(a.id.uuidString),
                    "night_id": a.nightRecord.map { .string($0.id.uuidString) } ?? .null,
                    "rig_id": .string(a.rigProfileId.uuidString),
                    "event_date": .string(iso.string(from: a.eventDate)),
                    "label": .string(a.label),
                    "detail": .string(a.detail),
                    "is_rig_mutating": .bool(a.isRigMutating),
                    "categories": .array(categories.map { .string($0) }),
                    "created_at": .string(iso.string(from: a.createdAt)),
                ])
            })
        }
    )

    // MARK: - list_ga_results

    static let listGAResults = MCPTool(
        name: "list_ga_results",
        description: "List parsed PHD2 Guiding Assistant runs. Returns the recommended RA and Dec min-move, polar-alignment error, Dec backlash, peak-to-peak RA, max rate of change, and high-frequency star motion. These are PHD2's own measurements (phd2Measurement source authority), reported as PHD2 gave them. Filter by rig_id or night_id. Most recent first.",
        inputSchema: filterSchema(night: true, defaultLimit: 200),
        invoke: { args, container in
            let nightArg = uuidArgument(args, "night_id")
            let rigArg = uuidArgument(args, "rig_id")
            if case .invalid = nightArg { return invalidID("night_id") }
            if case .invalid = rigArg { return invalidID("rig_id") }
            let limit = max(0, args["limit"]?.intValue ?? 200)

            var descriptor = FetchDescriptor<GAResultEntity>(
                sortBy: [SortDescriptor(\.runAt, order: .reverse)]
            )
            var rigFilter: UUID?
            switch (nightArg, rigArg) {
            case (.value(let night), let rig):
                descriptor.predicate = #Predicate { $0.nightRecord?.id == night }
                if case .value(let uuid) = rig { rigFilter = uuid }
            case (_, .value(let rig)):
                descriptor.predicate = #Predicate { $0.rigProfileId == rig }
            default:
                break
            }
            if rigFilter == nil { descriptor.fetchLimit = limit }
            let context = ModelContext(container)
            var results = (try? context.fetch(descriptor)) ?? []
            if let rigFilter {
                results = Array(results.filter { $0.rigProfileId == rigFilter }.prefix(limit))
            }

            let iso = ISO8601DateFormatter()
            return .array(results.map { g in
                .object([
                    "id": .string(g.id.uuidString),
                    "night_id": g.nightRecord.map { .string($0.id.uuidString) } ?? .null,
                    "rig_id": .string(g.rigProfileId.uuidString),
                    "run_at": .string(iso.string(from: g.runAt)),
                    "duration_sec": .integer(g.durationSec),
                    "recommended_ra_min_move_px": number(g.recommendedRAMinMovePx),
                    "recommended_dec_min_move_px": number(g.recommendedDecMinMovePx),
                    "recommended_exposure_sec": number(g.recommendedExposureSec),
                    "polar_align_error_arcmin": number(g.polarAlignErrorArcmin),
                    "dec_backlash_ms": number(g.decBacklashMs),
                    "ra_peak_to_peak_arcsec": number(g.raPeakToPeakArcsec),
                    "ra_max_rate_of_change_arcsec_per_sec": number(g.raMaxRateOfChangeArcsecPerSec),
                    "high_freq_star_motion_arcsec_rms": number(g.highFreqStarMotionArcsecRMS),
                ])
            })
        }
    )

    // MARK: - list_targets

    static let listTargets = MCPTool(
        name: "list_targets",
        description: "List target clusters: sessions grouped by RA/Dec proximity into the same sky object. Returns the catalog match (if any), session count, total integration time, and median RMS per target, so guiding on different sky objects can be compared for the same rig. Longest integration first.",
        inputSchema: filterSchema(night: false, defaultLimit: 100),
        invoke: { args, container in
            let rigArg = uuidArgument(args, "rig_id")
            if case .invalid = rigArg { return invalidID("rig_id") }
            let limit = max(0, args["limit"]?.intValue ?? 100)

            var descriptor = FetchDescriptor<TargetClusterEntity>(
                sortBy: [SortDescriptor(\.totalIntegrationMinutes, order: .reverse)]
            )
            if case .value(let rig) = rigArg {
                descriptor.predicate = #Predicate { $0.rigProfile?.id == rig }
            }
            descriptor.fetchLimit = limit
            let context = ModelContext(container)
            let targets = (try? context.fetch(descriptor)) ?? []

            return .array(targets.map { t in
                let nightIDs = (try? JSONDecoder().decode([String].self, from: t.nightRecordIdsData)) ?? []
                return .object([
                    "id": .string(t.id.uuidString),
                    "rig_id": .string(t.rigProfile?.id.uuidString ?? ""),
                    "center_ra_hours": .number(t.centerRA),
                    "center_dec_degrees": .number(t.centerDec),
                    "radius_deg": .number(t.radiusDeg),
                    "catalog_match": t.catalogMatch.map { .string($0) } ?? .null,
                    "session_count": .integer(t.sessionCount),
                    "total_integration_minutes": .number(t.totalIntegrationMinutes),
                    "median_rms_arcsec": .number(t.medianRMSArcsec),
                    "night_record_ids": .array(nightIDs.map { .string($0) }),
                ])
            })
        }
    )

    // MARK: - get_help_topic

    static let getHelpTopic = MCPTool(
        name: "get_help_topic",
        description: "Fetch an Ephemeris help topic's title and short summary by ID (for example 'variable-exposure-delays'). Use it to point the user at a learn-more topic when answering a question. Returns { id, title, summary }, or { error } for an unknown ID.",
        inputSchema: idSchema("topic_id", "Help topic ID (for example 'variable-exposure-delays')"),
        invoke: { args, _ in
            guard let id = args["topic_id"]?.stringValue else {
                return .object(["error": .string("missing topic_id")])
            }
            guard let topic = HelpTopic(rawValue: id) else {
                return .object(["error": .string("unknown topic_id: \(id)")])
            }
            return .object([
                "id": .string(topic.rawValue),
                "title": .string(topic.displayTitle),
                "summary": .string(MCPHelpSummaries.byTopicID[topic.rawValue] ?? ""),
            ])
        }
    )
}
