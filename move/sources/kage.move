/// Kage — Onchain Agent Memory Protocol
///
/// Pure memory layer. No fees. No external dependencies.
/// Fee enforcement is handled by kage_payments module.
///
/// Sui Mainnet — Sui Overflow 2026 Walrus Track
module kage::kage {
    use sui::object::{Self, UID, ID};
    use sui::tx_context::{Self, TxContext};
    use sui::transfer;
    use sui::event;
    use sui::table::{Self, Table};
    use sui::vec_map::{Self, VecMap};
    use std::string::{Self, String};
    use std::vector;
    use std::option::{Self, Option};

    // ─── Errors ───────────────────────────────────────────────────────────────
    const ENotAuthorized: u64        = 1;
    const EAgentNotRegistered: u64   = 2;
    const EInvalidBlobId: u64        = 3;
    const EInvalidTTL: u64           = 4;
    const EInvalidTag: u64           = 5;
    const EMemoryNotFound: u64       = 6;
    const EBridgeNotFound: u64       = 7;
    const EBridgeNotActive: u64      = 8;
    const ESubscriptionNotFound: u64 = 10;
    const EAgentInactive: u64        = 11;

    // ─── Constants ────────────────────────────────────────────────────────────
    const MAX_TAGS: u64        = 8;
    const MAX_BLOB_ID_LEN: u64 = 128;
    const MIN_TTL_EPOCHS: u64  = 1;
    const MAX_TTL_EPOCHS: u64  = 200;
    const BASE_REPUTATION: u64 = 100;
    const MAX_REPUTATION: u64  = 200;

    // ─── Structs ──────────────────────────────────────────────────────────────

    public struct MemoryEntry has store, copy, drop {
        id: u64,
        agent: address,
        blob_id: String,
        blob_hash: vector<u8>,
        tags: vector<String>,
        asset: String,
        action: String,
        outcome: String,
        confidence: u64,
        ttl_epochs: u64,
        written_epoch: u64,
        written_ms: u64,
        conflict_flag: bool,
        conflict_with: Option<u64>,
        weight: u64,
        namespace: String,
        inherited_from: Option<u64>,
        shared_from_graph: Option<ID>,
    }

    public struct AgentRecord has store, copy, drop {
        agent: address,
        name: String,
        namespace: String,
        reputation: u64,
        total_writes: u64,
        successful_outcomes: u64,
        failed_outcomes: u64,
        registered_at_ms: u64,
        active: bool,
    }

    public struct Subscription has store, copy, drop {
        id: u64,
        subscriber: address,
        watch_tags: vector<String>,
        watch_asset: String,
        watch_action: String,
        watch_namespace: String,
        active: bool,
        trigger_count: u64,
    }

    public struct Snapshot has store, copy, drop {
        snapshot_id: u64,
        taken_at_sequence: u64,
        taken_at_ms: u64,
        taken_by: address,
        description: String,
        memory_count: u64,
        namespace: String,
        latest_blob_id: String,
    }

    public struct CrossGraphBridge has key, store {
        id: UID,
        protocol_a: ID,
        protocol_b: ID,
        shared_namespace: String,
        created_by: address,
        active: bool,
        total_shared: u64,
    }

    public struct KageProtocol has key {
        id: UID,
        memory_index: Table<u64, MemoryEntry>,
        agent_registry: Table<address, AgentRecord>,
        subscriptions: Table<u64, Subscription>,
        snapshots: Table<u64, Snapshot>,
        namespace_index: VecMap<String, vector<u64>>,
        asset_index: VecMap<String, vector<u64>>,
        tag_index: VecMap<String, vector<u64>>,
        active_bridges: VecMap<ID, bool>,
        total_memories: u64,
        total_subscriptions: u64,
        total_snapshots: u64,
        total_conflicts: u64,
        admin: address,
    }

    public struct KageAdminCap has key, store {
        id: UID,
        protocol_id: ID,
    }

    // ─── Events ───────────────────────────────────────────────────────────────

    public struct MemoryWritten has copy, drop {
        memory_id: u64,
        agent: address,
        blob_id: String,
        tags: vector<String>,
        asset: String,
        action: String,
        confidence: u64,
        namespace: String,
        weight: u64,
        timestamp_ms: u64,
    }

    public struct MemoryTriggered has copy, drop {
        subscription_id: u64,
        subscriber: address,
        memory_id: u64,
        blob_id: String,
        asset: String,
        action: String,
        namespace: String,
        timestamp_ms: u64,
    }

    public struct ConflictDetected has copy, drop {
        memory_id_a: u64,
        memory_id_b: u64,
        agent_a: address,
        agent_b: address,
        asset: String,
        action_a: String,
        action_b: String,
        namespace: String,
        timestamp_ms: u64,
    }

    public struct ReputationUpdated has copy, drop {
        agent: address,
        old_rep: u64,
        new_rep: u64,
        reason: String,
        timestamp_ms: u64,
    }

    public struct SnapshotTaken has copy, drop {
        snapshot_id: u64,
        taken_at_sequence: u64,
        namespace: String,
        memory_count: u64,
        latest_blob_id: String,
        taken_by: address,
        timestamp_ms: u64,
    }

    public struct MemoryInherited has copy, drop {
        child_memory_id: u64,
        parent_memory_id: u64,
        child_agent: address,
        parent_agent: address,
        namespace: String,
        timestamp_ms: u64,
    }

    public struct CrossGraphMemoryShared has copy, drop {
        bridge_id: ID,
        memory_id: u64,
        source_protocol: ID,
        target_protocol: ID,
        shared_namespace: String,
        blob_id: String,
        timestamp_ms: u64,
    }

    public struct BridgeCreated has copy, drop {
        bridge_id: ID,
        protocol_a: ID,
        protocol_b: ID,
        shared_namespace: String,
        created_by: address,
        timestamp_ms: u64,
    }

    public struct OutcomeRecorded has copy, drop {
        memory_id: u64,
        agent: address,
        old_outcome: String,
        new_outcome: String,
        timestamp_ms: u64,
    }

    public struct MemoryQueried has copy, drop {
        memory_id: u64,
        queried_by: address,
        owner_namespace: String,
        is_cross_namespace: bool,
        timestamp_ms: u64,
    }

    // ─── Init ─────────────────────────────────────────────────────────────────

    fun init(ctx: &mut TxContext) {
        let admin = tx_context::sender(ctx);
        let uid   = object::new(ctx);
        let protocol_id = object::uid_to_inner(&uid);

        let protocol = KageProtocol {
            id: uid,
            memory_index:     table::new(ctx),
            agent_registry:   table::new(ctx),
            subscriptions:    table::new(ctx),
            snapshots:        table::new(ctx),
            namespace_index:  vec_map::empty(),
            asset_index:      vec_map::empty(),
            tag_index:        vec_map::empty(),
            active_bridges:   vec_map::empty(),
            total_memories:       0,
            total_subscriptions:  0,
            total_snapshots:      0,
            total_conflicts:      0,
            admin,
        };

        let cap = KageAdminCap { id: object::new(ctx), protocol_id };
        transfer::share_object(protocol);
        transfer::transfer(cap, admin);
    }

    // ─── Agent Registration (FREE) ────────────────────────────────────────────

    public entry fun register_agent(
        protocol: &mut KageProtocol,
        name: vector<u8>,
        namespace: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let agent = tx_context::sender(ctx);
        let now   = tx_context::epoch_timestamp_ms(ctx);

        if (table::contains(&protocol.agent_registry, agent)) {
            let r = table::borrow_mut(&mut protocol.agent_registry, agent);
            r.name      = string::utf8(name);
            r.namespace = string::utf8(namespace);
            r.active    = true;
        } else {
            table::add(&mut protocol.agent_registry, agent, AgentRecord {
                agent,
                name:      string::utf8(name),
                namespace: string::utf8(namespace),
                reputation:          BASE_REPUTATION,
                total_writes:        0,
                successful_outcomes: 0,
                failed_outcomes:     0,
                registered_at_ms:    now,
                active:              true,
            });
        };
    }

    public entry fun deregister_agent(
        protocol: &mut KageProtocol,
        ctx: &mut TxContext,
    ) {
        let agent = tx_context::sender(ctx);
        assert!(table::contains(&protocol.agent_registry, agent), EAgentNotRegistered);
        table::borrow_mut(&mut protocol.agent_registry, agent).active = false;
    }

    // ─── 1. Write Memory (FREE) ───────────────────────────────────────────────

    public entry fun write_memory(
        protocol: &mut KageProtocol,
        blob_id: vector<u8>,
        blob_hash: vector<u8>,
        tags_raw: vector<vector<u8>>,
        asset: vector<u8>,
        action: vector<u8>,
        confidence: u64,
        ttl_epochs: u64,
        namespace: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let agent = tx_context::sender(ctx);
        assert!(table::contains(&protocol.agent_registry, agent), EAgentNotRegistered);
        assert!(table::borrow(&protocol.agent_registry, agent).active, EAgentInactive);
        assert!(!vector::is_empty(&blob_id), EInvalidBlobId);
        assert!(vector::length(&blob_id) <= MAX_BLOB_ID_LEN, EInvalidBlobId);
        assert!(ttl_epochs >= MIN_TTL_EPOCHS && ttl_epochs <= MAX_TTL_EPOCHS, EInvalidTTL);
        assert!(vector::length(&tags_raw) <= MAX_TAGS, EInvalidTag);

        let now_ms        = tx_context::epoch_timestamp_ms(ctx);
        let current_epoch = tx_context::epoch(ctx);
        let memory_id     = protocol.total_memories;

        let agent_rec = table::borrow_mut(&mut protocol.agent_registry, agent);
        let weight    = agent_rec.reputation;
        agent_rec.total_writes = agent_rec.total_writes + 1;

        let mut tags = vector[];
        let mut i = 0;
        while (i < vector::length(&tags_raw)) {
            vector::push_back(&mut tags, string::utf8(*vector::borrow(&tags_raw, i)));
            i = i + 1;
        };

        let asset_str     = string::utf8(asset);
        let action_str    = string::utf8(action);
        let namespace_str = string::utf8(namespace);
        let blob_id_str   = string::utf8(blob_id);

        let (conflict_flag, conflict_with) = check_conflict(
            protocol, memory_id, &asset_str, &action_str, &namespace_str, agent, now_ms,
        );

        let entry = MemoryEntry {
            id: memory_id, agent,
            blob_id: blob_id_str, blob_hash, tags,
            asset: asset_str, action: action_str,
            outcome: string::utf8(b"PENDING"),
            confidence, ttl_epochs,
            written_epoch: current_epoch, written_ms: now_ms,
            conflict_flag, conflict_with, weight,
            namespace: namespace_str,
            inherited_from: option::none(),
            shared_from_graph: option::none(),
        };

        index_push(&mut protocol.namespace_index, &namespace_str, memory_id);
        index_push(&mut protocol.asset_index, &asset_str, memory_id);
        let mut ti = 0;
        while (ti < vector::length(&entry.tags)) {
            index_push(&mut protocol.tag_index, vector::borrow(&entry.tags, ti), memory_id);
            ti = ti + 1;
        };

        table::add(&mut protocol.memory_index, memory_id, entry);
        protocol.total_memories = protocol.total_memories + 1;

        event::emit(MemoryWritten {
            memory_id, agent, blob_id: blob_id_str, tags,
            asset: asset_str, action: action_str,
            confidence, namespace: namespace_str, weight, timestamp_ms: now_ms,
        });

        fire_triggers(
            protocol, memory_id, &blob_id_str,
            &tags, &asset_str, &action_str, &namespace_str, now_ms,
        );
    }

    // ─── Query Memory (called by payments contract) ───────────────────────────
    // Returns blob_id. Fee enforcement is done by kage_payments before calling this.

    public fun query_memory_internal(
        protocol: &mut KageProtocol,
        memory_id: u64,
        querier: address,
        ctx: &mut TxContext,
    ): (String, bool) {
        assert!(table::contains(&protocol.memory_index, memory_id), EMemoryNotFound);
        assert!(table::contains(&protocol.agent_registry, querier), EAgentNotRegistered);

        let mem_namespace = table::borrow(&protocol.memory_index, memory_id).namespace;
        let blob_id       = table::borrow(&protocol.memory_index, memory_id).blob_id;
        let querier_ns    = table::borrow(&protocol.agent_registry, querier).namespace;
        let is_cross      = querier_ns != mem_namespace;
        let now_ms        = tx_context::epoch_timestamp_ms(ctx);

        event::emit(MemoryQueried {
            memory_id, queried_by: querier,
            owner_namespace: mem_namespace,
            is_cross_namespace: is_cross,
            timestamp_ms: now_ms,
        });

        (blob_id, is_cross)
    }

    // ─── 3. Memory Inheritance ────────────────────────────────────────────────

    public entry fun inherit_memory(
        protocol: &mut KageProtocol,
        parent_id: u64,
        new_blob_id: vector<u8>,
        new_blob_hash: vector<u8>,
        tags_raw: vector<vector<u8>>,
        action: vector<u8>,
        confidence: u64,
        ttl_epochs: u64,
        ctx: &mut TxContext,
    ) {
        let agent = tx_context::sender(ctx);
        assert!(table::contains(&protocol.agent_registry, agent), EAgentNotRegistered);
        assert!(table::borrow(&protocol.agent_registry, agent).active, EAgentInactive);
        assert!(table::contains(&protocol.memory_index, parent_id), EMemoryNotFound);
        assert!(!vector::is_empty(&new_blob_id), EInvalidBlobId);
        assert!(ttl_epochs >= MIN_TTL_EPOCHS && ttl_epochs <= MAX_TTL_EPOCHS, EInvalidTTL);

        let now_ms        = tx_context::epoch_timestamp_ms(ctx);
        let current_epoch = tx_context::epoch(ctx);
        let memory_id     = protocol.total_memories;

        let parent_agent     = table::borrow(&protocol.memory_index, parent_id).agent;
        let parent_asset     = table::borrow(&protocol.memory_index, parent_id).asset;
        let parent_namespace = table::borrow(&protocol.memory_index, parent_id).namespace;

        let mut tags = vector[];
        let mut i = 0;
        while (i < vector::length(&tags_raw)) {
            vector::push_back(&mut tags, string::utf8(*vector::borrow(&tags_raw, i)));
            i = i + 1;
        };

        let agent_rec = table::borrow_mut(&mut protocol.agent_registry, agent);
        let weight    = agent_rec.reputation;
        agent_rec.total_writes = agent_rec.total_writes + 1;

        let action_str  = string::utf8(action);
        let blob_id_str = string::utf8(new_blob_id);

        let entry = MemoryEntry {
            id: memory_id, agent,
            blob_id: blob_id_str, blob_hash: new_blob_hash, tags,
            asset: parent_asset, action: action_str,
            outcome: string::utf8(b"PENDING"),
            confidence, ttl_epochs,
            written_epoch: current_epoch, written_ms: now_ms,
            conflict_flag: false, conflict_with: option::none(),
            weight, namespace: parent_namespace,
            inherited_from: option::some(parent_id),
            shared_from_graph: option::none(),
        };

        index_push(&mut protocol.namespace_index, &parent_namespace, memory_id);
        index_push(&mut protocol.asset_index, &parent_asset, memory_id);

        table::add(&mut protocol.memory_index, memory_id, entry);
        protocol.total_memories = protocol.total_memories + 1;

        event::emit(MemoryInherited {
            child_memory_id: memory_id, parent_memory_id: parent_id,
            child_agent: agent, parent_agent,
            namespace: parent_namespace, timestamp_ms: now_ms,
        });

        fire_triggers(
            protocol, memory_id, &blob_id_str,
            &tags, &parent_asset, &action_str, &parent_namespace, now_ms,
        );
    }

    // ─── 4. Temporal Snapshots (FREE) ─────────────────────────────────────────

    public entry fun take_snapshot(
        protocol: &mut KageProtocol,
        namespace: vector<u8>,
        description: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let agent = tx_context::sender(ctx);
        assert!(table::contains(&protocol.agent_registry, agent), EAgentNotRegistered);

        let now_ms        = tx_context::epoch_timestamp_ms(ctx);
        let snapshot_id   = protocol.total_snapshots;
        let namespace_str = string::utf8(namespace);

        let memory_count = if (vec_map::contains(&protocol.namespace_index, &namespace_str)) {
            vector::length(vec_map::get(&protocol.namespace_index, &namespace_str))
        } else { 0 };

        let latest_blob = get_latest_blob_in_namespace(protocol, &namespace_str);

        table::add(&mut protocol.snapshots, snapshot_id, Snapshot {
            snapshot_id,
            taken_at_sequence: protocol.total_memories,
            taken_at_ms: now_ms, taken_by: agent,
            description: string::utf8(description),
            memory_count, namespace: namespace_str,
            latest_blob_id: latest_blob,
        });
        protocol.total_snapshots = protocol.total_snapshots + 1;

        event::emit(SnapshotTaken {
            snapshot_id,
            taken_at_sequence: protocol.total_memories,
            namespace: namespace_str, memory_count,
            latest_blob_id: latest_blob,
            taken_by: agent, timestamp_ms: now_ms,
        });
    }

    // ─── 5. Cross-graph Bridge ────────────────────────────────────────────────

    public entry fun create_bridge(
        protocol_a: &mut KageProtocol,
        protocol_b: &mut KageProtocol,
        shared_namespace: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let creator = tx_context::sender(ctx);
        assert!(protocol_a.admin == creator || protocol_b.admin == creator, ENotAuthorized);

        let now_ms        = tx_context::epoch_timestamp_ms(ctx);
        let namespace_str = string::utf8(shared_namespace);
        let bridge_uid    = object::new(ctx);
        let bridge_id     = object::uid_to_inner(&bridge_uid);
        let id_a          = object::uid_to_inner(&protocol_a.id);
        let id_b          = object::uid_to_inner(&protocol_b.id);

        vec_map::insert(&mut protocol_a.active_bridges, bridge_id, true);
        vec_map::insert(&mut protocol_b.active_bridges, bridge_id, true);

        event::emit(BridgeCreated {
            bridge_id, protocol_a: id_a, protocol_b: id_b,
            shared_namespace: namespace_str,
            created_by: creator, timestamp_ms: now_ms,
        });

        transfer::share_object(CrossGraphBridge {
            id: bridge_uid, protocol_a: id_a, protocol_b: id_b,
            shared_namespace: namespace_str,
            created_by: creator, active: true, total_shared: 0,
        });
    }

    public entry fun share_memory_across(
        bridge: &mut CrossGraphBridge,
        source_protocol: &KageProtocol,
        target_protocol: &mut KageProtocol,
        memory_id: u64,
        ctx: &mut TxContext,
    ) {
        assert!(bridge.active, EBridgeNotActive);
        assert!(table::contains(&source_protocol.memory_index, memory_id), EMemoryNotFound);
        assert!(
            vec_map::contains(&source_protocol.active_bridges, &object::uid_to_inner(&bridge.id)),
            EBridgeNotFound
        );

        let source_id = object::uid_to_inner(&source_protocol.id);
        let target_id = object::uid_to_inner(&target_protocol.id);
        let now_ms    = tx_context::epoch_timestamp_ms(ctx);
        let new_id    = target_protocol.total_memories;
        let src       = table::borrow(&source_protocol.memory_index, memory_id);

        let mirrored = MemoryEntry {
            id: new_id, agent: src.agent,
            blob_id: src.blob_id, blob_hash: src.blob_hash,
            tags: src.tags, asset: src.asset, action: src.action,
            outcome: src.outcome, confidence: src.confidence,
            ttl_epochs: src.ttl_epochs,
            written_epoch: tx_context::epoch(ctx),
            written_ms: now_ms, conflict_flag: false,
            conflict_with: option::none(), weight: src.weight,
            namespace: bridge.shared_namespace,
            inherited_from: option::none(),
            shared_from_graph: option::some(source_id),
        };

        index_push(&mut target_protocol.namespace_index, &bridge.shared_namespace, new_id);
        index_push(&mut target_protocol.asset_index, &src.asset, new_id);

        table::add(&mut target_protocol.memory_index, new_id, mirrored);
        target_protocol.total_memories = target_protocol.total_memories + 1;
        bridge.total_shared = bridge.total_shared + 1;

        event::emit(CrossGraphMemoryShared {
            bridge_id: object::uid_to_inner(&bridge.id),
            memory_id: new_id,
            source_protocol: source_id, target_protocol: target_id,
            shared_namespace: bridge.shared_namespace,
            blob_id: src.blob_id, timestamp_ms: now_ms,
        });
    }

    // ─── Subscriptions (FREE) ─────────────────────────────────────────────────

    public entry fun subscribe(
        protocol: &mut KageProtocol,
        watch_tags_raw: vector<vector<u8>>,
        watch_asset: vector<u8>,
        watch_action: vector<u8>,
        watch_namespace: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let subscriber = tx_context::sender(ctx);
        let sub_id     = protocol.total_subscriptions;

        let mut watch_tags = vector[];
        let mut i = 0;
        while (i < vector::length(&watch_tags_raw)) {
            vector::push_back(&mut watch_tags, string::utf8(*vector::borrow(&watch_tags_raw, i)));
            i = i + 1;
        };

        table::add(&mut protocol.subscriptions, sub_id, Subscription {
            id: sub_id, subscriber, watch_tags,
            watch_asset:     string::utf8(watch_asset),
            watch_action:    string::utf8(watch_action),
            watch_namespace: string::utf8(watch_namespace),
            active: true, trigger_count: 0,
        });

        protocol.total_subscriptions = protocol.total_subscriptions + 1;
    }

    public entry fun unsubscribe(
        protocol: &mut KageProtocol,
        sub_id: u64,
        ctx: &mut TxContext,
    ) {
        let sender = tx_context::sender(ctx);
        assert!(table::contains(&protocol.subscriptions, sub_id), ESubscriptionNotFound);
        let sub = table::borrow_mut(&mut protocol.subscriptions, sub_id);
        assert!(sub.subscriber == sender, ENotAuthorized);
        sub.active = false;
    }

    // ─── Outcome + Reputation (FREE) ─────────────────────────────────────────

    public entry fun record_outcome(
        protocol: &mut KageProtocol,
        memory_id: u64,
        outcome: vector<u8>,
        ctx: &mut TxContext,
    ) {
        let sender = tx_context::sender(ctx);
        assert!(table::contains(&protocol.memory_index, memory_id), EMemoryNotFound);
        let mem = table::borrow_mut(&mut protocol.memory_index, memory_id);
        assert!(mem.agent == sender, ENotAuthorized);

        let outcome_str = string::utf8(outcome);
        let old_outcome = mem.outcome;
        mem.outcome = outcome_str;

        let now_ms = tx_context::epoch_timestamp_ms(ctx);

        event::emit(OutcomeRecorded {
            memory_id, agent: sender,
            old_outcome, new_outcome: outcome_str, timestamp_ms: now_ms,
        });

        if (table::contains(&protocol.agent_registry, sender)) {
            let rec     = table::borrow_mut(&mut protocol.agent_registry, sender);
            let old_rep = rec.reputation;
            let success = string::utf8(b"SUCCESS");
            let failure = string::utf8(b"FAILURE");

            if (outcome_str == success) {
                rec.successful_outcomes = rec.successful_outcomes + 1;
                if (rec.reputation < MAX_REPUTATION) { rec.reputation = rec.reputation + 2; };
            } else if (outcome_str == failure) {
                rec.failed_outcomes = rec.failed_outcomes + 1;
                if (rec.reputation > 5) { rec.reputation = rec.reputation - 5; }
                else { rec.reputation = 1; };
            };

            event::emit(ReputationUpdated {
                agent: sender, old_rep, new_rep: rec.reputation,
                reason: outcome_str, timestamp_ms: now_ms,
            });
        };
    }

    // ─── Read Functions ───────────────────────────────────────────────────────

    public fun get_memory_count(p: &KageProtocol): u64 { p.total_memories }
    public fun get_total_conflicts(p: &KageProtocol): u64 { p.total_conflicts }
    public fun get_total_snapshots(p: &KageProtocol): u64 { p.total_snapshots }

    public fun get_agent_reputation(p: &KageProtocol, agent: address): u64 {
        if (!table::contains(&p.agent_registry, agent)) return 0;
        table::borrow(&p.agent_registry, agent).reputation
    }

    public fun get_agent_namespace(p: &KageProtocol, agent: address): String {
        if (!table::contains(&p.agent_registry, agent)) return string::utf8(b"");
        table::borrow(&p.agent_registry, agent).namespace
    }

    public fun get_memory_blob_id(p: &KageProtocol, memory_id: u64): String {
        assert!(table::contains(&p.memory_index, memory_id), EMemoryNotFound);
        table::borrow(&p.memory_index, memory_id).blob_id
    }

    public fun get_memory_namespace(p: &KageProtocol, memory_id: u64): String {
        assert!(table::contains(&p.memory_index, memory_id), EMemoryNotFound);
        table::borrow(&p.memory_index, memory_id).namespace
    }

    public fun get_memory_conflict(p: &KageProtocol, memory_id: u64): bool {
        if (!table::contains(&p.memory_index, memory_id)) return false;
        table::borrow(&p.memory_index, memory_id).conflict_flag
    }

    public fun get_namespace_memory_count(p: &KageProtocol, namespace: &String): u64 {
        if (!vec_map::contains(&p.namespace_index, namespace)) return 0;
        vector::length(vec_map::get(&p.namespace_index, namespace))
    }

    public fun get_snapshot(p: &KageProtocol, snapshot_id: u64): (u64, u64, u64, String) {
        assert!(table::contains(&p.snapshots, snapshot_id), EMemoryNotFound);
        let s = table::borrow(&p.snapshots, snapshot_id);
        (s.snapshot_id, s.taken_at_sequence, s.memory_count, s.latest_blob_id)
    }

    public fun is_agent_registered(p: &KageProtocol, agent: address): bool {
        table::contains(&p.agent_registry, agent) &&
        table::borrow(&p.agent_registry, agent).active
    }

    // ─── Internal Helpers ─────────────────────────────────────────────────────

    fun check_conflict(
        protocol: &mut KageProtocol,
        new_id: u64,
        asset: &String,
        action: &String,
        namespace: &String,
        new_agent: address,
        now_ms: u64,
    ): (bool, Option<u64>) {
        let total = protocol.total_memories;
        if (total == 0) return (false, option::none());

        let buy  = string::utf8(b"BUY");
        let sell = string::utf8(b"SELL");
        if (*action != buy && *action != sell) return (false, option::none());

        let opposite = if (*action == buy) { sell } else { buy };
        let start    = if (total > 20) { total - 20 } else { 0 };
        let mut i    = start;

        while (i < total) {
            if (table::contains(&protocol.memory_index, i)) {
                let mem = table::borrow(&protocol.memory_index, i);
                if (
                    mem.asset     == *asset     &&
                    mem.namespace == *namespace  &&
                    mem.action    == opposite    &&
                    mem.agent     != new_agent   &&
                    !mem.conflict_flag
                ) {
                    protocol.total_conflicts = protocol.total_conflicts + 1;
                    event::emit(ConflictDetected {
                        memory_id_a: i, memory_id_b: new_id,
                        agent_a: mem.agent, agent_b: new_agent,
                        asset: *asset, action_a: opposite, action_b: *action,
                        namespace: *namespace, timestamp_ms: now_ms,
                    });
                    let cm = table::borrow_mut(&mut protocol.memory_index, i);
                    cm.conflict_flag = true;
                    cm.conflict_with = option::some(new_id);
                    return (true, option::some(i))
                };
            };
            i = i + 1;
        };
        (false, option::none())
    }

    fun fire_triggers(
        protocol: &mut KageProtocol,
        memory_id: u64,
        blob_id: &String,
        tags: &vector<String>,
        asset: &String,
        action: &String,
        namespace: &String,
        now_ms: u64,
    ) {
        let total_subs = protocol.total_subscriptions;
        let mut i = 0;
        while (i < total_subs) {
            if (table::contains(&protocol.subscriptions, i)) {
                let sub = table::borrow(&protocol.subscriptions, i);
                if (!sub.active) { i = i + 1; continue };
                let am = is_empty_str(&sub.watch_asset)     || sub.watch_asset     == *asset;
                let ac = is_empty_str(&sub.watch_action)    || sub.watch_action    == *action;
                let nm = is_empty_str(&sub.watch_namespace) || sub.watch_namespace == *namespace;
                let tm = vector::is_empty(&sub.watch_tags)  || tags_intersect(&sub.watch_tags, tags);
                if (am && ac && nm && tm) {
                    let sid = sub.id;
                    let sbr = sub.subscriber;
                    event::emit(MemoryTriggered {
                        subscription_id: sid, subscriber: sbr, memory_id,
                        blob_id: *blob_id, asset: *asset, action: *action,
                        namespace: *namespace, timestamp_ms: now_ms,
                    });
                    table::borrow_mut(&mut protocol.subscriptions, i).trigger_count =
                        table::borrow(&protocol.subscriptions, i).trigger_count + 1;
                };
            };
            i = i + 1;
        };
    }

    fun index_push(index: &mut VecMap<String, vector<u64>>, key: &String, value: u64) {
        if (vec_map::contains(index, key)) {
            vector::push_back(vec_map::get_mut(index, key), value);
        } else {
            vec_map::insert(index, *key, vector[value]);
        };
    }

    fun get_latest_blob_in_namespace(p: &KageProtocol, namespace: &String): String {
        if (!vec_map::contains(&p.namespace_index, namespace)) return string::utf8(b"");
        let ids = vec_map::get(&p.namespace_index, namespace);
        let len = vector::length(ids);
        if (len == 0) return string::utf8(b"");
        let last_id = *vector::borrow(ids, len - 1);
        if (!table::contains(&p.memory_index, last_id)) return string::utf8(b"");
        table::borrow(&p.memory_index, last_id).blob_id
    }

    fun is_empty_str(s: &String): bool { string::length(s) == 0 }

    fun tags_intersect(watch: &vector<String>, incoming: &vector<String>): bool {
        let mut i = 0;
        while (i < vector::length(watch)) {
            let tag = vector::borrow(watch, i);
            let mut j = 0;
            while (j < vector::length(incoming)) {
                if (tag == vector::borrow(incoming, j)) return true;
                j = j + 1;
            };
            i = i + 1;
        };
        false
    }

    #[test_only]
    public fun init_for_testing(ctx: &mut TxContext) { init(ctx); }
}
