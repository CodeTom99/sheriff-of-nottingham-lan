#pragma once

#include <array>
#include <cstdint>
#include <random>
#include <string>
#include <vector>

#include "third_party/nlohmann/json.hpp"

namespace ndh {

using json = nlohmann::json;

constexpr int kMaxPlayers = 5;
constexpr int kTypeCount = 15;
using Counts = std::array<int, kTypeCount>;

enum CardType : int {
	APPLE = 0,
	CHEESE = 1,
	BREAD = 2,
	CHICKEN = 3,
	PEPPER = 4,
	MEAD = 5,
	SILK = 6,
	CROSSBOW = 7,
	GREEN_APPLE = 8,
	GOLDEN_APPLE = 9,
	GOUDA_CHEESE = 10,
	BLEU_CHEESE = 11,
	RYE_BREAD = 12,
	PUMPERNICKEL_BREAD = 13,
	ROYAL_ROOSTER = 14,
};

enum class Phase {
	Market,
	Load,
	Declaration,
	Inspection,
	RoundEnd,
	GameOver,
};

struct CardDef {
	const char *id;
	bool legal;
	int value;
	int penalty;
	int count_3p;
	int count_4p;
	int king_bonus;
	int queen_bonus;
	bool royal;
	int count_as_type;
	int count_as_count;
};

extern const std::array<CardDef, kTypeCount> kCardDefs;

struct PlayerState {
	std::string name;
	int gold = 50;
	Counts hand{};
	Counts stand{};
	Counts bag{};
	bool bag_locked = false;
	bool declared = false;
	int declared_type = -1;
	int declared_count = 0;
	bool resolved = false;
	bool passed = false;
	bool inspected = false;
};

struct Offer {
	bool active = false;
	int gold = 0;
	Counts stand_goods{};
	Counts bag_goods{};
};

enum class PaymentPurpose {
	InspectionFine,
	SheriffCompensation,
};

struct PendingPayment {
	bool active = false;
	int debtor = -1;
	int creditor = -1;
	int remaining = 0;
	PaymentPurpose purpose = PaymentPurpose::InspectionFine;
	int target = -1;
};

class Engine {
public:
	Engine();

	json start_game(const json &config);
	json apply_action(int player_id, const json &action);
	json get_view(int viewer_id) const;
	static json get_catalog();

	bool is_started() const { return started_; }

private:
	friend struct EngineTestAccess;

	json fail(const std::string &message) const;
	json ok() const;

	// Setup helpers.
	void reset_all();
	void build_deck();
	void deal_opening();
	void build_market_queue();
	void build_declaration_queue();
	int market_current() const;
	int declaration_current() const;

	// Deck helpers.
	void shuffle_draw_pile();
	int draw_from_deck();
	void reshuffle_from_discards();
	void draw_to_hand_size(int player_id, int *drawn_out);
	void add_to_pile(int pile, const Counts &cards);
	bool pile_has_cards() const;

	// Phase transitions.
	void enter_load();
	void enter_declaration();
	void enter_inspection();
	void enter_round_end();
	void finish_round(int sheriff_player);
	void finish_game();
	void reset_round_fields();

	// Action handlers.
	json action_market(int player, const json &action);
	json action_load(int player, const json &action);
	json action_declare(int player, const json &action);
	json action_select_target(int player, const json &action);
	json action_offer(int player, const json &action);
	json action_accept_offer(int player, const json &action);
	json action_inspect(int player, const json &action);
	json action_pass(int player, const json &action);
	json action_cancel_target(int player, const json &action);
	json action_pay_debt(int player, const json &action);
	json action_end_round(int player, const json &action);

	// Resolution helpers.
	void resolve_pass(int merchant, bool take_bribe);
	void resolve_inspect(int merchant, int discard_pile);
	void pay_player(int debtor, int creditor, int amount, PaymentPurpose purpose, int target);
	void maybe_finish_inspection();
	bool offer_is_valid_for_player(int player, const Offer &offer, std::string *error_out) const;
	bool can_pay_offer(int player, const Offer &offer, std::string *error_out) const;
	void append_event(json event);
	void append_phase_event();

	// View helpers.
	json card_counts_json(const Counts &cards) const;
	json pile_json(const std::vector<int> &pile) const;
	json offer_json() const;
	json pending_json() const;
	json player_view(int id, int viewer_id) const;
	json log_json() const;
	int total_stand_goods(int player) const;
	int effective_legal_count(int player, int legal_type) const;
	int goods_value(int player) const;
	int legal_card_count(int player) const;
	int contraband_card_count(int player) const;
	json compute_scores() const;

	// Card data helpers.
	static bool is_legal_type(int type);
	static int sum_counts(const Counts &cards);
	static bool counts_valid(const Counts &cards);
	static bool parse_counts(const json &value, Counts &out, std::string &error, bool allow_missing = true);
	static const char *phase_name(Phase phase);
	static const char *purpose_name(PaymentPurpose purpose);

	// State.
	std::array<PlayerState, kMaxPlayers> players_{};
	int player_count_ = 0;
	int sheriff_ = -1;
	int round_ = 0;
	int total_rounds_ = 0;
	Phase phase_ = Phase::Market;
	bool started_ = false;
	bool use_royal_goods_ = false;
	int hand_size_ = 6;
	int remove_random_ = 0;
	bool quick_game_ = false;

	std::vector<int> draw_pile_;
	std::array<std::vector<int>, 2> discard_piles_;
	std::mt19937_64 rng_;
	uint64_t seed_ = 0;

	std::vector<int> market_queue_;
	size_t market_pos_ = 0;
	std::vector<int> declaration_queue_;
	size_t declaration_pos_ = 0;

	int target_ = -1;
	Offer offer_;
	PendingPayment pending_;

	json log_ = json::array();
	json final_view_ = json::object();
};

} // namespace ndh
