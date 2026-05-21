/// Kage Payments — Fee Enforcement Layer
///
/// Separate from kage.move so the core protocol has zero coin dependencies.
/// Agents call this contract to pay fees before querying Kage memory.
///
/// Fee Model (hardcoded, forever):
///   - query own namespace    → 0.001 SUI
///   - query cross-namespace  → 0.01 SUI
///   - inherit memory         → 0.001 SUI
///   - share cross-graph      → 0.01 SUI
///   - withdraw_fees()        → admin only
///
/// Sui Mainnet — Sui Overflow 2026 Walrus Track
module kage::kage_payments {
    use sui::object::{Self, UID, ID};
    use sui::tx_context::{Self, TxContext};
    use sui::transfer;
    use sui::event;
    use sui::coin::{Self, Coin};
    use sui::balance::{Self, Balance};
    use sui::sui::SUI;

    // ─── Errors ───────────────────────────────────────────────────────────────
    const ENotAuthorized: u64    = 1;
    const EInsufficientFee: u64  = 2;

    // ─── Fee Constants ────────────────────────────────────────────────────────
    // SUI has 9 decimals
    // 0.001 SUI = 1_000_000 MIST
    // 0.010 SUI = 10_000_000 MIST
    const FEE_OWN_QUERY: u64   = 1_000_000;
    const FEE_CROSS_QUERY: u64 = 10_000_000;

    // ─── Structs ──────────────────────────────────────────────────────────────

    public struct KagePayments has key {
        id: UID,
        treasury: Balance<SUI>,
        total_fees_collected: u64,
        total_queries: u64,
        total_cross_queries: u64,
        admin: address,
        kage_protocol_id: ID,
    }

    public struct KagePaymentsAdminCap has key, store {
        id: UID,
        payments_id: ID,
    }

    // ─── Events ───────────────────────────────────────────────────────────────

    public struct QueryPaid has copy, drop {
        payer: address,
        memory_id: u64,
        is_cross_namespace: bool,
        fee_paid: u64,
        timestamp_ms: u64,
    }

    public struct InheritancePaid has copy, drop {
        payer: address,
        parent_memory_id: u64,
        fee_paid: u64,
        timestamp_ms: u64,
    }

    public struct CrossSharePaid has copy, drop {
        payer: address,
        memory_id: u64,
        fee_paid: u64,
        timestamp_ms: u64,
    }

    public struct FeesWithdrawn has copy, drop {
        amount: u64,
        recipient: address,
        timestamp_ms: u64,
    }

    // ─── Init ─────────────────────────────────────────────────────────────────

    fun init(ctx: &mut TxContext) {
        let admin  = tx_context::sender(ctx);
        let uid    = object::new(ctx);
        let pay_id = object::uid_to_inner(&uid);

        // kage_protocol_id is set after deploy via set_protocol_id
        // using a zero ID placeholder — update after kage.move deploys
        let payments = KagePayments {
            id: uid,
            treasury: balance::zero<SUI>(),
            total_fees_collected: 0,
            total_queries: 0,
            total_cross_queries: 0,
            admin,
            kage_protocol_id: object::id_from_address(@0x0),
        };

        let cap = KagePaymentsAdminCap {
            id: object::new(ctx),
            payments_id: pay_id,
        };

        transfer::share_object(payments);
        transfer::transfer(cap, admin);
    }

    // ─── Admin: Set Protocol ID ───────────────────────────────────────────────

    public entry fun set_protocol_id(
        payments: &mut KagePayments,
        cap: &KagePaymentsAdminCap,
        protocol_id: address,
        _ctx: &mut TxContext,
    ) {
        assert!(object::uid_to_inner(&payments.id) == cap.payments_id, ENotAuthorized);
        payments.kage_protocol_id = object::id_from_address(protocol_id);
    }

    // ─── Pay for Own-namespace Query ──────────────────────────────────────────

    public entry fun pay_query_own(
        payments: &mut KagePayments,
        memory_id: u64,
        fee: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let payer  = tx_context::sender(ctx);
        let now_ms = tx_context::epoch_timestamp_ms(ctx);

        assert!(coin::value(&fee) >= FEE_OWN_QUERY, EInsufficientFee);

        let mut fee_bal = coin::into_balance(fee);
        let collected   = balance::split(&mut fee_bal, FEE_OWN_QUERY);
        balance::join(&mut payments.treasury, collected);

        payments.total_fees_collected = payments.total_fees_collected + FEE_OWN_QUERY;
        payments.total_queries        = payments.total_queries + 1;

        // Return change
        if (balance::value(&fee_bal) > 0) {
            transfer::public_transfer(coin::from_balance(fee_bal, ctx), payer);
        } else {
            balance::destroy_zero(fee_bal);
        };

        event::emit(QueryPaid {
            payer, memory_id,
            is_cross_namespace: false,
            fee_paid: FEE_OWN_QUERY,
            timestamp_ms: now_ms,
        });
    }

    // ─── Pay for Cross-namespace Query ────────────────────────────────────────

    public entry fun pay_query_cross(
        payments: &mut KagePayments,
        memory_id: u64,
        fee: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let payer  = tx_context::sender(ctx);
        let now_ms = tx_context::epoch_timestamp_ms(ctx);

        assert!(coin::value(&fee) >= FEE_CROSS_QUERY, EInsufficientFee);

        let mut fee_bal = coin::into_balance(fee);
        let collected   = balance::split(&mut fee_bal, FEE_CROSS_QUERY);
        balance::join(&mut payments.treasury, collected);

        payments.total_fees_collected  = payments.total_fees_collected + FEE_CROSS_QUERY;
        payments.total_queries         = payments.total_queries + 1;
        payments.total_cross_queries   = payments.total_cross_queries + 1;

        if (balance::value(&fee_bal) > 0) {
            transfer::public_transfer(coin::from_balance(fee_bal, ctx), payer);
        } else {
            balance::destroy_zero(fee_bal);
        };

        event::emit(QueryPaid {
            payer, memory_id,
            is_cross_namespace: true,
            fee_paid: FEE_CROSS_QUERY,
            timestamp_ms: now_ms,
        });
    }

    // ─── Pay for Memory Inheritance ───────────────────────────────────────────

    public entry fun pay_inheritance(
        payments: &mut KagePayments,
        parent_memory_id: u64,
        fee: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let payer  = tx_context::sender(ctx);
        let now_ms = tx_context::epoch_timestamp_ms(ctx);

        assert!(coin::value(&fee) >= FEE_OWN_QUERY, EInsufficientFee);

        let mut fee_bal = coin::into_balance(fee);
        let collected   = balance::split(&mut fee_bal, FEE_OWN_QUERY);
        balance::join(&mut payments.treasury, collected);

        payments.total_fees_collected = payments.total_fees_collected + FEE_OWN_QUERY;
        payments.total_queries        = payments.total_queries + 1;

        if (balance::value(&fee_bal) > 0) {
            transfer::public_transfer(coin::from_balance(fee_bal, ctx), payer);
        } else {
            balance::destroy_zero(fee_bal);
        };

        event::emit(InheritancePaid {
            payer, parent_memory_id,
            fee_paid: FEE_OWN_QUERY,
            timestamp_ms: now_ms,
        });
    }

    // ─── Pay for Cross-graph Share ────────────────────────────────────────────

    public entry fun pay_cross_share(
        payments: &mut KagePayments,
        memory_id: u64,
        fee: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let payer  = tx_context::sender(ctx);
        let now_ms = tx_context::epoch_timestamp_ms(ctx);

        assert!(coin::value(&fee) >= FEE_CROSS_QUERY, EInsufficientFee);

        let mut fee_bal = coin::into_balance(fee);
        let collected   = balance::split(&mut fee_bal, FEE_CROSS_QUERY);
        balance::join(&mut payments.treasury, collected);

        payments.total_fees_collected = payments.total_fees_collected + FEE_CROSS_QUERY;
        payments.total_queries        = payments.total_queries + 1;
        payments.total_cross_queries  = payments.total_cross_queries + 1;

        if (balance::value(&fee_bal) > 0) {
            transfer::public_transfer(coin::from_balance(fee_bal, ctx), payer);
        } else {
            balance::destroy_zero(fee_bal);
        };

        event::emit(CrossSharePaid {
            payer, memory_id,
            fee_paid: FEE_CROSS_QUERY,
            timestamp_ms: now_ms,
        });
    }

    // ─── Withdraw Fees (Admin Only) ───────────────────────────────────────────

    public entry fun withdraw_fees(
        payments: &mut KagePayments,
        cap: &KagePaymentsAdminCap,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext,
    ) {
        assert!(object::uid_to_inner(&payments.id) == cap.payments_id, ENotAuthorized);
        assert!(balance::value(&payments.treasury) >= amount, EInsufficientFee);

        let now_ms    = tx_context::epoch_timestamp_ms(ctx);
        let withdrawn = balance::split(&mut payments.treasury, amount);
        transfer::public_transfer(coin::from_balance(withdrawn, ctx), recipient);

        event::emit(FeesWithdrawn { amount, recipient, timestamp_ms: now_ms });
    }

    // ─── Read Functions ───────────────────────────────────────────────────────

    public fun get_treasury_balance(p: &KagePayments): u64 { balance::value(&p.treasury) }
    public fun get_total_fees(p: &KagePayments): u64 { p.total_fees_collected }
    public fun get_total_queries(p: &KagePayments): u64 { p.total_queries }
    public fun get_total_cross_queries(p: &KagePayments): u64 { p.total_cross_queries }
    public fun get_fee_own(): u64 { FEE_OWN_QUERY }
    public fun get_fee_cross(): u64 { FEE_CROSS_QUERY }

    #[test_only]
    public fun init_for_testing(ctx: &mut TxContext) { init(ctx); }
}
