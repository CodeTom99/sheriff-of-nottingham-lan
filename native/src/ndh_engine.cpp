#include "ndh_engine.h"

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <numeric>
#include <stdexcept>

namespace ndh {

const std::array<CardDef, kTypeCount> kCardDefs = {{
	{"apple", true, 2, 2, 48, 48, 20, 10, false, -1, 0},
	{"cheese", true, 3, 2, 36, 36, 15, 10, false, -1, 0},
	{"bread", true, 3, 2, 0, 36, 15, 10, false, -1, 0},
	{"chicken", true, 4, 2, 24, 24, 10, 5, false, -1, 0},
	{"pepper", false, 6, 4, 18, 22, 0, 0, false, -1, 0},
	{"mead", false, 7, 4, 16, 21, 0, 0, false, -1, 0},
	{"silk", false, 8, 4, 9, 12, 0, 0, false, -1, 0},
	{"crossbow", false, 9, 4, 5, 5, 0, 0, false, -1, 0},
	{"green_apple", false, 4, 3, 2, 2, 0, 0, true, APPLE, 2},
	{"golden_apple", false, 6, 4, 1, 2, 0, 0, true, APPLE, 3},
	{"gouda_cheese", false, 6, 4, 2, 2, 0, 0, true, CHEESE, 2},
	{"bleu_cheese", false, 9, 5, 0, 1, 0, 0, true, CHEESE, 3},
	{"rye_bread", false, 6, 4, 0, 2, 0, 0, true, BREAD, 2},
	{"pumpernickel_bread", false, 9, 5, 0, 1, 0, 0, true, BREAD, 3},
	{"royal_rooster", false, 8, 4, 1, 2, 0, 0, true, CHICKEN, 2},
}};

namespace {

int read_int(const json &object, const char *key, bool required, int fallback = 0) {
	if (!object.contains(key)) {
		if (required) {
			throw std::runtime_error(std::string("missing field: ") + key);
		}
		return fallback;
	}
	const json &value = object.at(key);
	if (!value.is_number_integer()) {
		throw std::runtime_error(std::string("field must be an integer: ") + key);
	}
	return value.get<int>();
}

json counts_json_array(const Counts &counts) {
	json result = json::array();
	for (int value : counts) {
		result.push_back(value);
	}
	return result;
}

} // namespace

Engine::Engine() = default;

json Engine::ok() const {
	return json{{"ok", true}};
}

json Engine::fail(const std::string &message) const {
	return json{{"ok", false}, {"error", message}};
}

void Engine::append_event(json event) {
	log_.push_back(std::move(event));
}

void Engine::append_phase_event() {
	append_event(json{{"event", "phase"}, {"phase", phase_name(phase_)}, {"round", round_}});
}

const char *Engine::phase_name(Phase phase) {
	switch (phase) {
		case Phase::Market:
			return "market";
		case Phase::Load:
			return "load";
		case Phase::Declaration:
			return "declaration";
		case Phase::Inspection:
			return "inspection";
		case Phase::RoundEnd:
			return "round_end";
		case Phase::GameOver:
			return "game_over";
	}
	return "unknown";
}

const char *Engine::purpose_name(PaymentPurpose purpose) {
	switch (purpose) {
		case PaymentPurpose::InspectionFine:
			return "inspection_fine";
		case PaymentPurpose::SheriffCompensation:
			return "sheriff_compensation";
	}
	return "unknown";
}

bool Engine::is_legal_type(int type) {
	return type >= APPLE && type <= CHICKEN;
}

int Engine::sum_counts(const Counts &cards) {
	int total = 0;
	for (int count : cards) {
		total += count;
	}
	return total;
}

bool Engine::counts_valid(const Counts &cards) {
	for (int count : cards) {
		if (count < 0) {
			return false;
		}
	}
	return true;
}

bool Engine::parse_counts(const json &value, Counts &out, std::string &error, bool allow_missing) {
	out.fill(0);
	if (value.is_null()) {
		if (allow_missing) {
			return true;
		}
		error = "counts array is required";
		return false;
	}
	if (!value.is_array() || value.size() != kTypeCount) {
		error = "counts must be an array of " + std::to_string(kTypeCount) + " integers";
		return false;
	}
	for (int i = 0; i < kTypeCount; ++i) {
		if (!value.at(i).is_number_integer()) {
			error = "counts must contain integers";
			return false;
		}
		int count = value.at(i).get<int>();
		if (count < 0) {
			error = "counts cannot be negative";
			return false;
		}
		out[i] = count;
	}
	return true;
}

json Engine::card_counts_json(const Counts &cards) const {
	return counts_json_array(cards);
}

json Engine::pile_json(const std::vector<int> &pile) const {
	json result = json::array();
	for (auto it = pile.rbegin(); it != pile.rend(); ++it) {
		result.push_back(*it);
	}
	return result;
}

void Engine::reset_all() {
	players_.fill(PlayerState{});
	player_count_ = 0;
	sheriff_ = -1;
	round_ = 0;
	total_rounds_ = 0;
	phase_ = Phase::Market;
	started_ = false;
	use_royal_goods_ = false;
	hand_size_ = 6;
	remove_random_ = 0;
	quick_game_ = false;
	draw_pile_.clear();
	discard_piles_[0].clear();
	discard_piles_[1].clear();
	seed_ = 0;
	market_queue_.clear();
	market_pos_ = 0;
	declaration_queue_.clear();
	declaration_pos_ = 0;
	target_ = -1;
	offer_ = Offer{};
	pending_ = PendingPayment{};
	log_ = json::array();
	final_view_ = json::object();
}

void Engine::shuffle_draw_pile() {
	std::shuffle(draw_pile_.begin(), draw_pile_.end(), rng_);
}

void Engine::build_deck() {
	draw_pile_.clear();
	for (int type = 0; type < kTypeCount; ++type) {
		const CardDef &def = kCardDefs[type];
		if (def.royal && !use_royal_goods_) {
			continue;
		}
		const int count = (player_count_ == 3) ? def.count_3p : def.count_4p;
		for (int i = 0; i < count; ++i) {
			draw_pile_.push_back(type);
		}
	}
	shuffle_draw_pile();
	if (remove_random_ > 0) {
		const int remove_count = std::min(remove_random_, static_cast<int>(draw_pile_.size()));
		for (int i = 0; i < remove_count; ++i) {
			draw_pile_.pop_back();
		}
	}
}

void Engine::reshuffle_from_discards() {
	bool moved_any = false;
	for (int pile_index = 0; pile_index < 2; ++pile_index) {
		std::vector<int> &pile = discard_piles_[pile_index];
		const size_t keep_count = std::min<size_t>(5, pile.size());
		const size_t take_count = pile.size() - keep_count;
		if (take_count > 0) {
			draw_pile_.insert(draw_pile_.end(), pile.begin(), pile.begin() + static_cast<std::ptrdiff_t>(take_count));
			pile.erase(pile.begin(), pile.begin() + static_cast<std::ptrdiff_t>(take_count));
			moved_any = true;
		}
	}
	if (moved_any) {
		shuffle_draw_pile();
	}
	append_event(json{{"event", "reshuffle"}, {"deck_count", draw_pile_.size()}});
}

int Engine::draw_from_deck() {
	if (draw_pile_.empty()) {
		reshuffle_from_discards();
	}
	if (draw_pile_.empty()) {
		return -1;
	}
	const int card = draw_pile_.back();
	draw_pile_.pop_back();
	return card;
}

void Engine::draw_to_hand_size(int player_id, int *drawn_out) {
	int drawn = 0;
	while (sum_counts(players_[player_id].hand) < hand_size_) {
		const int card = draw_from_deck();
		if (card < 0) {
			break;
		}
		players_[player_id].hand[card]++;
		drawn++;
	}
	if (drawn_out != nullptr) {
		*drawn_out = drawn;
	}
}

void Engine::add_to_pile(int pile, const Counts &cards) {
	for (int type = 0; type < kTypeCount; ++type) {
		for (int i = 0; i < cards[type]; ++i) {
			discard_piles_[pile].push_back(type);
		}
	}
}

bool Engine::pile_has_cards() const {
	return !draw_pile_.empty() || !discard_piles_[0].empty() || !discard_piles_[1].empty();
}

void Engine::deal_opening() {
	for (int player = 0; player < player_count_; ++player) {
		for (int i = 0; i < hand_size_; ++i) {
			const int card = draw_from_deck();
			if (card >= 0) {
				players_[player].hand[card]++;
			}
		}
	}
	for (int pile = 0; pile < 2; ++pile) {
		for (int i = 0; i < 5; ++i) {
			const int card = draw_from_deck();
			if (card >= 0) {
				discard_piles_[pile].push_back(card);
			}
		}
	}
}

void Engine::build_market_queue() {
	market_queue_.clear();
	for (int offset = 1; offset < player_count_; ++offset) {
		market_queue_.push_back((sheriff_ + offset) % player_count_);
	}
	market_pos_ = 0;
}

void Engine::build_declaration_queue() {
	declaration_queue_.clear();
	for (int offset = 1; offset < player_count_; ++offset) {
		declaration_queue_.push_back((sheriff_ + offset) % player_count_);
	}
	declaration_pos_ = 0;
}

int Engine::market_current() const {
	if (phase_ != Phase::Market || market_pos_ >= market_queue_.size()) {
		return -1;
	}
	return market_queue_[market_pos_];
}

int Engine::declaration_current() const {
	if (phase_ != Phase::Declaration || declaration_pos_ >= declaration_queue_.size()) {
		return -1;
	}
	return declaration_queue_[declaration_pos_];
}

json Engine::start_game(const json &config) {
	try {
		reset_all();

		if (!config.is_object()) {
			return fail("config must be an object");
		}

		// Optional rules. All values are validated before any game state is created.
		bool use_royal = false;
		int hand_size = 6;
		int remove_random = 0;
		if (config.contains("use_royal_goods")) {
			const json &value = config.at("use_royal_goods");
			if (!value.is_boolean()) {
				return fail("use_royal_goods must be a boolean");
			}
			use_royal = value.get<bool>();
		}
		if (config.contains("hand_size")) {
			const json &value = config.at("hand_size");
			if (!value.is_number_integer()) {
				return fail("hand_size must be an integer (6 or 7)");
			}
			hand_size = value.get<int>();
			if (hand_size != 6 && hand_size != 7) {
				return fail("hand_size must be 6 or 7");
			}
		}
		if (config.contains("remove_random")) {
			const json &value = config.at("remove_random");
			if (value.is_boolean()) {
				remove_random = value.get<bool>() ? 10 : 0;
			} else if (value.is_number_integer()) {
				remove_random = value.get<int>();
			} else {
				return fail("remove_random must be 0 or 10 (or a boolean)");
			}
			if (remove_random != 0 && remove_random != 10) {
				return fail("remove_random must be 0 or 10");
			}
		}
		bool quick_game = false;
		if (config.contains("quick_game")) {
			const json &value = config.at("quick_game");
			if (value.is_boolean()) {
				quick_game = value.get<bool>();
			} else if (value.is_number_integer()) {
				const int flag = value.get<int>();
				if (flag != 0 && flag != 1) {
					return fail("quick_game must be true/false or 1/0");
				}
				quick_game = (flag == 1);
			} else {
				return fail("quick_game must be a boolean or 0/1 integer");
			}
		}
		use_royal_goods_ = use_royal;
		hand_size_ = hand_size;
		remove_random_ = remove_random;
		quick_game_ = quick_game;

		if (!config.contains("players") || !config.at("players").is_array()) {
			return fail("players array is required");
		}
		const json &player_list = config.at("players");
		const int count = static_cast<int>(player_list.size());
		if (count < 3 || count > kMaxPlayers) {
			return fail("Sheriff of Nottingham supports 3 to 5 players");
		}
		player_count_ = count;
		for (int i = 0; i < count; ++i) {
			if (!player_list.at(i).is_string()) {
				return fail("player names must be strings");
			}
			std::string name = player_list.at(i).get<std::string>();
			if (name.empty()) {
				name = "Player " + std::to_string(i + 1);
			}
			players_[i].name = name;
			players_[i].gold = 50;
		}

		if (config.contains("seed") && config.at("seed").is_number_integer()) {
			seed_ = config.at("seed").get<uint64_t>();
		} else {
			std::random_device device;
			seed_ = (static_cast<uint64_t>(device()) << 32) ^
					static_cast<uint64_t>(device()) ^
					static_cast<uint64_t>(std::chrono::high_resolution_clock::now().time_since_epoch().count());
		}
		rng_.seed(seed_);

		if (quick_game_) {
			// Fast game: every player serves as Sheriff exactly once.
			total_rounds_ = player_count_;
		} else {
			total_rounds_ = (player_count_ == 3) ? (player_count_ * 3) : (player_count_ * 2);
		}

		if (config.contains("starting_sheriff") && config.at("starting_sheriff").is_number_integer()) {
			const int requested = config.at("starting_sheriff").get<int>();
			if (requested < 0 || requested >= player_count_) {
				return fail("starting_sheriff is out of range");
			}
			sheriff_ = requested;
		} else {
			sheriff_ = static_cast<int>(rng_() % static_cast<uint64_t>(player_count_));
		}

		build_deck();
		deal_opening();

		round_ = 1;
		phase_ = Phase::Market;
		build_market_queue();
		started_ = true;

		const json options = json{
				{"use_royal_goods", use_royal_goods_},
				{"hand_size", hand_size_},
				{"remove_random", remove_random_},
				{"quick_game", quick_game_},
		};
		append_event(json{
				{"event", "game_start"},
				{"players", player_list},
				{"total_rounds", total_rounds_},
				{"sheriff", sheriff_},
				{"options", options},
		});
		if (remove_random_ > 0) {
			append_event(json{{"event", "random_remove"}, {"count", remove_random_}});
		}
		append_event(json{{"event", "round_start"}, {"round", round_}, {"sheriff", sheriff_}});

		return ok();
	} catch (const std::exception &error) {
		reset_all();
		return fail(error.what());
	}
}

void Engine::enter_load() {
	phase_ = Phase::Load;
	append_phase_event();
}

void Engine::enter_declaration() {
	phase_ = Phase::Declaration;
	build_declaration_queue();
	append_phase_event();
}

void Engine::enter_inspection() {
	phase_ = Phase::Inspection;
	target_ = -1;
	offer_ = Offer{};
	append_phase_event();
}

void Engine::enter_round_end() {
	phase_ = Phase::RoundEnd;
	target_ = -1;
	offer_ = Offer{};
	append_phase_event();
}

void Engine::maybe_finish_inspection() {
	for (int player = 0; player < player_count_; ++player) {
		if (player == sheriff_) {
			continue;
		}
		if (!players_[player].resolved) {
			return;
		}
	}
	enter_round_end();
}

void Engine::reset_round_fields() {
	for (int player = 0; player < player_count_; ++player) {
		PlayerState &state = players_[player];
		state.bag.fill(0);
		state.bag_locked = false;
		state.declared = false;
		state.declared_type = -1;
		state.declared_count = 0;
		state.resolved = false;
		state.passed = false;
		state.inspected = false;
	}
	target_ = -1;
	offer_ = Offer{};
	declaration_queue_.clear();
	declaration_pos_ = 0;
}

json Engine::compute_scores() const {
	std::array<int, kMaxPlayers> bonus{};
	json bonus_details = json::array();
	for (int player = 0; player < player_count_; ++player) {
		bonus[player] = 0;
		bonus_details.push_back(json::array());
	}

	for (int type = APPLE; type <= CHICKEN; ++type) {
		std::array<int, kMaxPlayers> counts{};
		for (int player = 0; player < player_count_; ++player) {
			// King/Queen races count physical legal cards plus the converted
			// value of Royal Goods that count as this legal type.
			counts[player] = effective_legal_count(player, type);
		}
		int highest = 0;
		for (int player = 0; player < player_count_; ++player) {
			highest = std::max(highest, counts[player]);
		}
		if (highest <= 0) {
			continue;
		}
		std::vector<int> kings;
		for (int player = 0; player < player_count_; ++player) {
			if (counts[player] == highest) {
				kings.push_back(player);
			}
		}
		const CardDef &def = kCardDefs[type];
		if (kings.size() > 1) {
			const int amount = (def.king_bonus + def.queen_bonus) / static_cast<int>(kings.size());
			for (int king : kings) {
				bonus[king] += amount;
				bonus_details[king].push_back(json{{"type", type}, {"role", "king"}, {"amount", amount}});
			}
			continue;
		}

		const int king = kings.front();
		bonus[king] += def.king_bonus;
		bonus_details[king].push_back(json{{"type", type}, {"role", "king"}, {"amount", def.king_bonus}});

		int second_highest = 0;
		for (int player = 0; player < player_count_; ++player) {
			if (player != king) {
				second_highest = std::max(second_highest, counts[player]);
			}
		}
		if (second_highest <= 0) {
			continue;
		}
		std::vector<int> queens;
		for (int player = 0; player < player_count_; ++player) {
			if (player != king && counts[player] == second_highest) {
				queens.push_back(player);
			}
		}
		if (queens.empty()) {
			continue;
		}
		const int amount = def.queen_bonus / static_cast<int>(queens.size());
		for (int queen : queens) {
			bonus[queen] += amount;
			bonus_details[queen].push_back(json{{"type", type}, {"role", "queen"}, {"amount", amount}});
		}
	}

	json rows = json::array();
	for (int player = 0; player < player_count_; ++player) {
		int legal_value = 0;
		int contraband_value = 0;
		int legal_count = 0;
		int contraband_count = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			const int count = players_[player].stand[type];
			if (is_legal_type(type)) {
				legal_count += count;
				legal_value += count * kCardDefs[type].value;
			} else {
				contraband_count += count;
				contraband_value += count * kCardDefs[type].value;
			}
		}
		const int goods_value = legal_value + contraband_value;
		const int total = players_[player].gold + goods_value + bonus[player];
		rows.push_back(json{
				{"player", player},
				{"gold", players_[player].gold},
				{"legal_value", legal_value},
				{"contraband_value", contraband_value},
				{"goods_value", goods_value},
				{"bonus", bonus[player]},
				{"total", total},
				{"legal_count", legal_count},
				{"contraband_count", contraband_count},
				{"bonuses", bonus_details[player]},
				{"stand", counts_json_array(players_[player].stand)},
		});
	}

	std::vector<int> order(player_count_);
	std::iota(order.begin(), order.end(), 0);
	std::stable_sort(order.begin(), order.end(), [&](int a, int b) {
		const json &row_a = rows[a];
		const json &row_b = rows[b];
		if (row_a.at("total") != row_b.at("total")) {
			return row_a.at("total").get<int>() > row_b.at("total").get<int>();
		}
		if (row_a.at("legal_count") != row_b.at("legal_count")) {
			return row_a.at("legal_count").get<int>() > row_b.at("legal_count").get<int>();
		}
		if (row_a.at("contraband_count") != row_b.at("contraband_count")) {
			return row_a.at("contraband_count").get<int>() > row_b.at("contraband_count").get<int>();
		}
		return a < b;
	});

	json scoreboard = json::array();
	int rank = 0;
	int previous_total = -999999;
	int previous_legal = -999999;
	int previous_contraband = -999999;
	for (size_t index = 0; index < order.size(); ++index) {
		const int player = order[index];
		const int total = rows[player].at("total").get<int>();
		const int legal_count = rows[player].at("legal_count").get<int>();
		const int contraband_count = rows[player].at("contraband_count").get<int>();
		if (index == 0 || total != previous_total || legal_count != previous_legal || contraband_count != previous_contraband) {
			rank = static_cast<int>(index) + 1;
			previous_total = total;
			previous_legal = legal_count;
			previous_contraband = contraband_count;
		}
		json row = rows[player];
		row["rank"] = rank;
		scoreboard.push_back(row);
	}

	json winners = json::array();
	if (!scoreboard.empty()) {
		const json &first = scoreboard.front();
		for (const json &row : scoreboard) {
			if (row.at("total") == first.at("total") &&
					row.at("legal_count") == first.at("legal_count") &&
					row.at("contraband_count") == first.at("contraband_count")) {
				winners.push_back(row.at("player"));
			}
		}
	}
	return json{{"scoreboard", scoreboard}, {"winners", winners}};
}

void Engine::finish_game() {
	phase_ = Phase::GameOver;
	target_ = -1;
	offer_ = Offer{};
	pending_ = PendingPayment{};
	for (int player = 0; player < player_count_; ++player) {
		players_[player].hand.fill(0);
		players_[player].bag.fill(0);
	}
	final_view_ = compute_scores();
	append_event(json{{"event", "game_over"}, {"winners", final_view_.at("winners")}});
}

void Engine::finish_round(int sheriff_player) {
	(void)sheriff_player;
	if (round_ >= total_rounds_) {
		finish_game();
		return;
	}
	json draws = json::array();
	for (int player = 0; player < player_count_; ++player) {
		int drawn = 0;
		draw_to_hand_size(player, &drawn);
		draws.push_back(drawn);
	}
	append_event(json{{"event", "round_draw"}, {"draws", draws}});
	reset_round_fields();
	sheriff_ = (sheriff_ + 1) % player_count_;
	round_++;
	phase_ = Phase::Market;
	build_market_queue();
	append_event(json{{"event", "round_start"}, {"round", round_}, {"sheriff", sheriff_}});
}

int Engine::total_stand_goods(int player) const {
	return sum_counts(players_[player].stand);
}

int Engine::effective_legal_count(int player, int legal_type) const {
	int total = players_[player].stand[legal_type];
	for (int type = 0; type < kTypeCount; ++type) {
		const CardDef &def = kCardDefs[type];
		if (def.count_as_type == legal_type && def.count_as_count > 0) {
			total += players_[player].stand[type] * def.count_as_count;
		}
	}
	return total;
}

int Engine::goods_value(int player) const {
	int value = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		value += players_[player].stand[type] * kCardDefs[type].value;
	}
	return value;
}

int Engine::legal_card_count(int player) const {
	int count = 0;
	for (int type = APPLE; type <= CHICKEN; ++type) {
		count += players_[player].stand[type];
	}
	return count;
}

int Engine::contraband_card_count(int player) const {
	int count = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		if (!is_legal_type(type)) {
			count += players_[player].stand[type];
		}
	}
	return count;
}

json Engine::apply_action(int player_id, const json &action) {
	if (!started_) {
		return fail("game has not started");
	}
	if (player_id < 0 || player_id >= player_count_) {
		return fail("invalid player");
	}
	if (phase_ == Phase::GameOver) {
		return fail("game is already over");
	}
	if (!action.is_object() || !action.contains("type") || !action.at("type").is_string()) {
		return fail("action must be an object with a type");
	}

	try {
		const std::string action_type = action.at("type").get<std::string>();
		if (pending_.active && action_type != "pay_debt") {
			return fail("a debt payment is pending");
		}

		if (action_type == "market") {
			return action_market(player_id, action);
		}
		if (action_type == "load_bag") {
			return action_load(player_id, action);
		}
		if (action_type == "declare") {
			return action_declare(player_id, action);
		}
		if (action_type == "select_target") {
			return action_select_target(player_id, action);
		}
		if (action_type == "offer") {
			return action_offer(player_id, action);
		}
		if (action_type == "accept_offer") {
			return action_accept_offer(player_id, action);
		}
		if (action_type == "inspect") {
			return action_inspect(player_id, action);
		}
		if (action_type == "pass") {
			return action_pass(player_id, action);
		}
		if (action_type == "cancel_target") {
			return action_cancel_target(player_id, action);
		}
		if (action_type == "pay_debt") {
			return action_pay_debt(player_id, action);
		}
		if (action_type == "end_round") {
			return action_end_round(player_id, action);
		}
		return fail("unknown action type: " + action_type);
	} catch (const std::exception &error) {
		return fail(error.what());
	}
}

json Engine::action_market(int player, const json &action) {
	if (phase_ != Phase::Market) {
		return fail("not in the market phase");
	}
	if (player != market_current()) {
		return fail("it is not your market turn");
	}

	PlayerState &state = players_[player];
	if (!action.contains("set_aside")) {
		return fail("set_aside is required");
	}
	Counts set_aside{};
	std::string error;
	if (!parse_counts(action.at("set_aside"), set_aside, error, false)) {
		return fail(error);
	}
	const int set_aside_count = sum_counts(set_aside);
	if (set_aside_count > 5) {
		return fail("you may set aside at most five cards");
	}
	const int hand_count = sum_counts(state.hand);
	if (set_aside_count > hand_count) {
		return fail("you cannot set aside more cards than you hold");
	}
	for (int type = 0; type < kTypeCount; ++type) {
		if (set_aside[type] > state.hand[type]) {
			return fail("you cannot set aside more copies than you hold");
		}
	}

	const int take_0 = read_int(action, "take_pile_0", false, 0);
	const int take_1 = read_int(action, "take_pile_1", false, 0);
	const int discard_pile = read_int(action, "discard_pile", false, 0);
	if (discard_pile < 0 || discard_pile > 1) {
		return fail("discard_pile must be 0 or 1");
	}
	if (take_0 < 0 || take_1 < 0) {
		return fail("draw counts cannot be negative");
	}
	if (take_0 > static_cast<int>(discard_piles_[0].size()) || take_1 > static_cast<int>(discard_piles_[1].size())) {
		return fail("not enough cards in that discard pile");
	}
	if (take_0 + take_1 > set_aside_count) {
		return fail("you cannot draw more cards than you set aside");
	}
	if (set_aside_count == 0 && (take_0 > 0 || take_1 > 0)) {
		return fail("you cannot draw cards without setting cards aside");
	}

	for (int type = 0; type < kTypeCount; ++type) {
		state.hand[type] -= set_aside[type];
	}

	json taken = json::array();
	for (int i = 0; i < take_0; ++i) {
		const int card = discard_piles_[0].back();
		discard_piles_[0].pop_back();
		state.hand[card]++;
		taken.push_back(card);
	}
	for (int i = 0; i < take_1; ++i) {
		const int card = discard_piles_[1].back();
		discard_piles_[1].pop_back();
		state.hand[card]++;
		taken.push_back(card);
	}

	int drawn_from_deck = 0;
	const int remaining = set_aside_count - take_0 - take_1;
	for (int i = 0; i < remaining; ++i) {
		const int card = draw_from_deck();
		if (card < 0) {
			break;
		}
		state.hand[card]++;
		drawn_from_deck++;
	}

	add_to_pile(discard_pile, set_aside);

	append_event(json{
			{"event", "market_draw"},
			{"player", player},
			{"set_aside", counts_json_array(set_aside)},
			{"took_discard", taken},
			{"from_deck", drawn_from_deck},
			{"discard_pile", discard_pile},
	});

	market_pos_++;
	if (market_pos_ >= market_queue_.size()) {
		enter_load();
	}
	return ok();
}

json Engine::action_load(int player, const json &action) {
	if (phase_ != Phase::Load) {
		return fail("not in the load phase");
	}
	if (player == sheriff_) {
		return fail("the Sheriff does not load a bag");
	}
	PlayerState &state = players_[player];
	if (state.bag_locked) {
		return fail("your bag is already closed");
	}
	if (!action.contains("cards")) {
		return fail("cards is required");
	}
	Counts cards{};
	std::string error;
	if (!parse_counts(action.at("cards"), cards, error, false)) {
		return fail(error);
	}
	const int total = sum_counts(cards);
	if (total < 1 || total > 5) {
		return fail("you must put one to five goods in the bag");
	}
	for (int type = 0; type < kTypeCount; ++type) {
		if (cards[type] > state.hand[type]) {
			return fail("you do not hold that many of that good");
		}
	}

	state.bag = cards;
	for (int type = 0; type < kTypeCount; ++type) {
		state.hand[type] -= cards[type];
	}
	state.bag_locked = true;
	state.resolved = false;

	append_event(json{{"event", "bag_loaded"}, {"player", player}});

	bool all_loaded = true;
	for (int i = 0; i < player_count_; ++i) {
		if (i == sheriff_) {
			continue;
		}
		if (!players_[i].bag_locked) {
			all_loaded = false;
			break;
		}
	}
	if (all_loaded) {
		enter_declaration();
	}
	return ok();
}

json Engine::action_declare(int player, const json &action) {
	if (phase_ != Phase::Declaration) {
		return fail("not in the declaration phase");
	}
	if (player != declaration_current()) {
		return fail("it is not your turn to declare");
	}
	PlayerState &state = players_[player];
	if (!state.bag_locked) {
		return fail("you have not closed a bag");
	}
	if (state.declared) {
		return fail("you have already declared");
	}

	const int goods = read_int(action, "goods", true);
	const int count = read_int(action, "count", true);
	if (!is_legal_type(goods)) {
		return fail("you may only declare legal goods");
	}
	if (count < 1) {
		return fail("the declared count must be at least one");
	}
	if (count != sum_counts(state.bag)) {
		return fail("you must declare the exact number of cards in your bag");
	}

	state.declared = true;
	state.declared_type = goods;
	state.declared_count = count;
	append_event(json{
			{"event", "declared"},
			{"player", player},
			{"goods", goods},
			{"count", count},
	});

	declaration_pos_++;
	if (declaration_pos_ >= declaration_queue_.size()) {
		enter_inspection();
	}
	return ok();
}

json Engine::action_select_target(int player, const json &action) {
	if (phase_ != Phase::Inspection) {
		return fail("not in the inspection phase");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may choose a bag");
	}
	if (target_ != -1) {
		return fail("finish or cancel the current bag first");
	}
	const int target = read_int(action, "target", true);
	if (target < 0 || target >= player_count_ || target == sheriff_) {
		return fail("invalid bag target");
	}
	if (players_[target].resolved) {
		return fail("that bag is already resolved");
	}
	target_ = target;
	offer_ = Offer{};
	append_event(json{{"event", "target_selected"}, {"sheriff", player}, {"target", target}});
	return ok();
}

json Engine::action_offer(int player, const json &action) {
	if (phase_ != Phase::Inspection || target_ == -1) {
		return fail("no bag is currently under negotiation");
	}
	if (player != target_) {
		return fail("only the merchant whose bag is under negotiation may offer a bribe");
	}
	PlayerState &state = players_[player];
	const int gold = read_int(action, "gold", false, 0);
	if (gold < 0) {
		return fail("the gold offer cannot be negative");
	}
	Counts stand_goods{};
	Counts bag_goods{};
	std::string error;
	if (!parse_counts(action.contains("stand_goods") ? action.at("stand_goods") : json(), stand_goods, error)) {
		return fail(error);
	}
	if (!parse_counts(action.contains("bag_goods") ? action.at("bag_goods") : json(), bag_goods, error)) {
		return fail(error);
	}
	if (gold > state.gold) {
		return fail("you do not have that much gold");
	}
	for (int type = 0; type < kTypeCount; ++type) {
		if (stand_goods[type] > state.stand[type]) {
			return fail("you cannot offer goods you do not have in your stand");
		}
	}
	if (sum_counts(bag_goods) > state.declared_count) {
		return fail("you cannot promise more bag cards than the declared bag size");
	}

	offer_ = Offer{};
	offer_.gold = gold;
	offer_.stand_goods = stand_goods;
	offer_.bag_goods = bag_goods;
	offer_.active = (gold > 0 || sum_counts(stand_goods) > 0 || sum_counts(bag_goods) > 0);
	return ok();
}

bool Engine::can_pay_offer(int player, const Offer &offer, std::string *error_out) const {
	if (!offer.active) {
		if (error_out != nullptr) {
			*error_out = "there is no active offer";
		}
		return false;
	}
	const PlayerState &state = players_[player];
	if (offer.gold < 0 || offer.gold > state.gold) {
		if (error_out != nullptr) {
			*error_out = "the offer's gold is no longer available";
		}
		return false;
	}
	for (int type = 0; type < kTypeCount; ++type) {
		if (offer.stand_goods[type] < 0 || offer.stand_goods[type] > state.stand[type]) {
			if (error_out != nullptr) {
				*error_out = "the offer's stand goods are no longer available";
			}
			return false;
		}
		if (offer.bag_goods[type] < 0) {
			if (error_out != nullptr) {
				*error_out = "the offer's bag goods are invalid";
			}
			return false;
		}
	}
	if (sum_counts(offer.bag_goods) > state.declared_count) {
		if (error_out != nullptr) {
			*error_out = "the offer promises too many bag cards";
		}
		return false;
	}
	return true;
}

bool Engine::offer_is_valid_for_player(int player, const Offer &offer, std::string *error_out) const {
	return can_pay_offer(player, offer, error_out);
}

json Engine::action_accept_offer(int player, const json &action) {
	(void)action;
	if (phase_ != Phase::Inspection || target_ == -1) {
		return fail("no bag is currently under negotiation");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may accept a bribe");
	}
	std::string error;
	if (!can_pay_offer(target_, offer_, &error)) {
		return fail(error);
	}
	resolve_pass(target_, true);
	return ok();
}

json Engine::action_inspect(int player, const json &action) {
	if (phase_ != Phase::Inspection || target_ == -1) {
		return fail("no bag is currently under negotiation");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may inspect a bag");
	}
	const int discard_pile = read_int(action, "discard_pile", false, 0);
	if (discard_pile < 0 || discard_pile > 1) {
		return fail("discard_pile must be 0 or 1");
	}
	resolve_inspect(target_, discard_pile);
	return ok();
}

json Engine::action_pass(int player, const json &action) {
	(void)action;
	if (phase_ != Phase::Inspection || target_ == -1) {
		return fail("no bag is currently under negotiation");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may let a bag pass");
	}
	resolve_pass(target_, false);
	return ok();
}

json Engine::action_cancel_target(int player, const json &action) {
	(void)action;
	if (phase_ != Phase::Inspection || target_ == -1) {
		return fail("no bag is currently under negotiation");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may cancel a negotiation");
	}
	target_ = -1;
	offer_ = Offer{};
	return ok();
}

json Engine::action_pay_debt(int player, const json &action) {
	if (!pending_.active) {
		return fail("there is no debt to pay");
	}
	if (player != pending_.debtor) {
		return fail("this is not your debt");
	}
	if (!action.contains("goods")) {
		return fail("goods is required");
	}
	Counts goods{};
	std::string error;
	if (!parse_counts(action.at("goods"), goods, error, false)) {
		return fail(error);
	}
	PlayerState &debtor = players_[player];
	for (int type = 0; type < kTypeCount; ++type) {
		if (goods[type] > debtor.stand[type]) {
			return fail("you cannot give goods you do not have in your stand");
		}
	}

	const int remaining = pending_.remaining;
	int legal_stand_count = 0;
	int legal_selected_count = 0;
	int legal_stand_value = 0;
	int legal_selected_value = 0;
	int contraband_stand_count = 0;
	int contraband_selected_count = 0;
	int contraband_selected_value = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		if (is_legal_type(type)) {
			legal_stand_count += debtor.stand[type];
			legal_selected_count += goods[type];
			legal_stand_value += debtor.stand[type] * kCardDefs[type].value;
			legal_selected_value += goods[type] * kCardDefs[type].value;
		} else {
			contraband_stand_count += debtor.stand[type];
			contraband_selected_count += goods[type];
			contraband_selected_value += goods[type] * kCardDefs[type].value;
		}
	}

	if (legal_stand_value >= remaining) {
		if (contraband_selected_count > 0) {
			return fail("you have enough legal goods; contraband cannot be used to pay this debt");
		}
		if (legal_selected_value < remaining) {
			return fail("the goods you selected are not worth enough to clear the debt");
		}
	} else {
		if (legal_selected_count != legal_stand_count) {
			return fail("you must hand over all of your legal goods first");
		}
		if (legal_stand_value + contraband_selected_value < remaining &&
				contraband_selected_count != contraband_stand_count) {
			return fail("you must hand over enough contraband to make up the difference");
		}
	}

	PlayerState &creditor = players_[pending_.creditor];
	for (int type = 0; type < kTypeCount; ++type) {
		debtor.stand[type] -= goods[type];
		creditor.stand[type] += goods[type];
	}

	append_event(json{
			{"event", "debt_paid"},
			{"from", player},
			{"to", pending_.creditor},
			{"reason", purpose_name(pending_.purpose)},
			{"goods", counts_json_array(goods)},
	});
	pending_ = PendingPayment{};
	return ok();
}

json Engine::action_end_round(int player, const json &action) {
	(void)action;
	if (phase_ != Phase::RoundEnd) {
		return fail("not at the end of the round");
	}
	if (player != sheriff_) {
		return fail("only the Sheriff may end the round");
	}
	finish_round(player);
	return ok();
}

void Engine::resolve_pass(int merchant, bool take_bribe) {
	PlayerState &merchant_state = players_[merchant];
	PlayerState &sheriff_state = players_[sheriff_];

	int bribe_gold = 0;
	Counts bribed_stand{};
	Counts bribed_bag_promised{};
	Counts bribed_bag_paid{};

	if (take_bribe) {
		bribe_gold = offer_.gold;
		bribed_stand = offer_.stand_goods;
		bribed_bag_promised = offer_.bag_goods;

		merchant_state.gold -= bribe_gold;
		sheriff_state.gold += bribe_gold;

		for (int type = 0; type < kTypeCount; ++type) {
			const int stand_amount = offer_.stand_goods[type];
			merchant_state.stand[type] -= stand_amount;
			sheriff_state.stand[type] += stand_amount;

			const int bag_amount = std::min(offer_.bag_goods[type], merchant_state.bag[type]);
			merchant_state.bag[type] -= bag_amount;
			sheriff_state.stand[type] += bag_amount;
			bribed_bag_paid[type] = bag_amount;
		}
	}

	Counts revealed_legal{};
	int revealed_contraband_count = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		if (is_legal_type(type)) {
			revealed_legal[type] = merchant_state.bag[type];
		} else {
			revealed_contraband_count += merchant_state.bag[type];
		}
		merchant_state.stand[type] += merchant_state.bag[type];
	}
	merchant_state.bag.fill(0);
	merchant_state.resolved = true;
	merchant_state.passed = true;
	merchant_state.inspected = false;

	json event = {
			{"event", "bag_passed"},
			{"player", merchant},
			{"bribed", take_bribe},
			{"declared", json{{"goods", merchant_state.declared_type}, {"count", merchant_state.declared_count}}},
			{"revealed_legal", counts_json_array(revealed_legal)},
			{"revealed_contraband_count", revealed_contraband_count},
	};
	if (take_bribe) {
		event["bribe"] = json{
				{"gold", bribe_gold},
				{"stand_goods", counts_json_array(bribed_stand)},
				{"bag_goods_promised", counts_json_array(bribed_bag_promised)},
				{"bag_goods_paid", counts_json_array(bribed_bag_paid)},
		};
	} else {
		event["bribe"] = nullptr;
	}
	append_event(event);

	target_ = -1;
	offer_ = Offer{};
	maybe_finish_inspection();
}

void Engine::resolve_inspect(int merchant, int discard_pile) {
	PlayerState &merchant_state = players_[merchant];
	PlayerState &sheriff_state = players_[sheriff_];

	const int declared_goods = merchant_state.declared_type;
	const int declared_count = merchant_state.declared_count;
	const Counts contents = merchant_state.bag;

	Counts kept{};
	Counts confiscated{};
	if (declared_goods >= 0 && declared_goods < kTypeCount) {
		kept[declared_goods] = contents[declared_goods];
	}
	for (int type = 0; type < kTypeCount; ++type) {
		if (type != declared_goods) {
			confiscated[type] = contents[type];
		}
	}
	const bool truthful = (sum_counts(confiscated) == 0 && sum_counts(contents) == declared_count);

	if (truthful) {
		for (int type = 0; type < kTypeCount; ++type) {
			merchant_state.stand[type] += contents[type];
		}
		int compensation = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			compensation += contents[type] * kCardDefs[type].penalty;
		}
		merchant_state.bag.fill(0);
		merchant_state.resolved = true;
		merchant_state.passed = false;
		merchant_state.inspected = true;

		append_event(json{
				{"event", "bag_inspected"},
				{"player", merchant},
				{"truthful", true},
				{"declared", json{{"goods", declared_goods}, {"count", declared_count}}},
				{"contents", counts_json_array(contents)},
				{"kept", counts_json_array(contents)},
				{"confiscated", counts_json_array(Counts{})},
				{"compensation", compensation},
				{"fine", 0},
				{"discard_pile", nullptr},
		});

		target_ = -1;
		offer_ = Offer{};
		pay_player(sheriff_, merchant, compensation, PaymentPurpose::SheriffCompensation, merchant);
		maybe_finish_inspection();
	} else {
		for (int type = 0; type < kTypeCount; ++type) {
			merchant_state.stand[type] += kept[type];
		}
		add_to_pile(discard_pile, confiscated);
		int fine = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			fine += confiscated[type] * kCardDefs[type].penalty;
		}
		merchant_state.bag.fill(0);
		merchant_state.resolved = true;
		merchant_state.passed = false;
		merchant_state.inspected = true;

		append_event(json{
				{"event", "bag_inspected"},
				{"player", merchant},
				{"truthful", false},
				{"declared", json{{"goods", declared_goods}, {"count", declared_count}}},
				{"contents", counts_json_array(contents)},
				{"kept", counts_json_array(kept)},
				{"confiscated", counts_json_array(confiscated)},
				{"compensation", 0},
				{"fine", fine},
				{"discard_pile", discard_pile},
		});

		target_ = -1;
		offer_ = Offer{};
		pay_player(merchant, sheriff_, fine, PaymentPurpose::InspectionFine, merchant);
		maybe_finish_inspection();
	}
	(void)sheriff_state;
}

void Engine::pay_player(int debtor, int creditor, int amount, PaymentPurpose purpose, int target) {
	if (amount <= 0) {
		return;
	}
	PlayerState &debtor_state = players_[debtor];
	PlayerState &creditor_state = players_[creditor];
	const int gold_paid = std::min(amount, debtor_state.gold);
	debtor_state.gold -= gold_paid;
	creditor_state.gold += gold_paid;
	const int remaining = amount - gold_paid;

	json event = {
			{"event", "payment"},
			{"from", debtor},
			{"to", creditor},
			{"reason", purpose_name(purpose)},
			{"amount", amount},
			{"gold_paid", gold_paid},
			{"remaining", remaining},
			{"pending", false},
	};

	if (remaining > 0) {
		if (total_stand_goods(debtor) > 0) {
			pending_.active = true;
			pending_.debtor = debtor;
			pending_.creditor = creditor;
			pending_.remaining = remaining;
			pending_.purpose = purpose;
			pending_.target = target;
			event["pending"] = true;
			event["waived"] = false;
		} else {
			event["waived"] = true;
		}
	}
	append_event(event);
}

json Engine::offer_json() const {
	if (!offer_.active) {
		return nullptr;
	}
	return json{
			{"active", true},
			{"gold", offer_.gold},
			{"stand_goods", counts_json_array(offer_.stand_goods)},
			{"bag_goods", counts_json_array(offer_.bag_goods)},
	};
}

json Engine::pending_json() const {
	if (!pending_.active) {
		return nullptr;
	}
	int legal_value = 0;
	for (int type = APPLE; type <= CHICKEN; ++type) {
		legal_value += players_[pending_.debtor].stand[type] * kCardDefs[type].value;
	}
	return json{
			{"active", true},
			{"debtor", pending_.debtor},
			{"creditor", pending_.creditor},
			{"remaining", pending_.remaining},
			{"purpose", purpose_name(pending_.purpose)},
			{"target", pending_.target},
			{"legal_total_value", legal_value},
			{"debtor_has_goods", total_stand_goods(pending_.debtor) > 0},
	};
}

json Engine::player_view(int id, int viewer_id) const {
	const PlayerState &state = players_[id];
	json view;
	view["id"] = id;
	view["name"] = state.name;
	view["gold"] = state.gold;
	view["is_sheriff"] = (id == sheriff_);
	view["bag_locked"] = state.bag_locked;
	view["resolved"] = state.resolved;
	view["passed"] = state.passed;
	view["inspected"] = state.inspected;
	if (state.declared) {
		view["declaration"] = json{{"goods", state.declared_type}, {"count", state.declared_count}};
	} else {
		view["declaration"] = nullptr;
	}
	view["legal"] = json::array({state.stand[APPLE], state.stand[CHEESE], state.stand[BREAD], state.stand[CHICKEN]});
	view["legal_count"] = legal_card_count(id);
	view["contraband_count"] = contraband_card_count(id);
	view["stand_revealed"] = (id == viewer_id) || (phase_ == Phase::GameOver);
	if (id == viewer_id || phase_ == Phase::GameOver) {
		view["stand"] = card_counts_json(state.stand);
		Counts contraband{};
		for (int type = 0; type < kTypeCount; ++type) {
			if (!is_legal_type(type)) {
				contraband[type] = state.stand[type];
			}
		}
		view["contraband"] = card_counts_json(contraband);
	} else {
		view["stand"] = nullptr;
		view["contraband"] = nullptr;
	}
	if (id == viewer_id) {
		view["hand"] = card_counts_json(state.hand);
		view["hand_count"] = sum_counts(state.hand);
		view["bag"] = card_counts_json(state.bag);
		view["bag_count"] = sum_counts(state.bag);
	} else {
		view["hand"] = nullptr;
		view["hand_count"] = nullptr;
		view["bag"] = nullptr;
		view["bag_count"] = nullptr;
	}
	return view;
}

json Engine::log_json() const {
	return log_;
}

json Engine::get_view(int viewer_id) const {
	if (!started_) {
		return fail("game has not started");
	}
	if (viewer_id < 0 || viewer_id >= player_count_) {
		return fail("invalid viewer");
	}

	json view;
	view["ok"] = true;
	view["started"] = true;
	view["phase"] = phase_name(phase_);
	view["round"] = round_;
	view["total_rounds"] = total_rounds_;
	view["player_count"] = player_count_;
	view["sheriff"] = sheriff_;
	view["options"] = json{
			{"use_royal_goods", use_royal_goods_},
			{"hand_size", hand_size_},
			{"remove_random", remove_random_},
			{"quick_game", quick_game_},
	};
	view["you"] = viewer_id;
	view["deck_count"] = draw_pile_.size();
	view["discard_piles"] = json::array({pile_json(discard_piles_[0]), pile_json(discard_piles_[1])});

	view["market"] = json{
			{"queue", market_queue_},
			{"position", market_pos_},
			{"current", market_current()},
	};
	view["declaration"] = json{
			{"queue", declaration_queue_},
			{"position", declaration_pos_},
			{"current", declaration_current()},
	};

	json unresolved = json::array();
	for (int i = 0; i < player_count_; ++i) {
		if (i != sheriff_ && !players_[i].resolved) {
			unresolved.push_back(i);
		}
	}
	view["inspection"] = json{
			{"target", target_},
			{"unresolved", unresolved},
			{"offer", (target_ != -1) ? offer_json() : nullptr},
	};
	view["pending"] = pending_json();

	json players = json::array();
	for (int i = 0; i < player_count_; ++i) {
		players.push_back(player_view(i, viewer_id));
	}
	view["players"] = players;
	view["log"] = log_json();

	if (phase_ == Phase::GameOver) {
		view["game_over"] = final_view_;
	}
	return view;
}

json Engine::get_catalog() {
	json types = json::array();
	for (const CardDef &def : kCardDefs) {
		types.push_back(json{
				{"id", def.id},
				{"legal", def.legal},
				{"value", def.value},
				{"penalty", def.penalty},
				{"count_3p", def.count_3p},
				{"count_4p", def.count_4p},
				{"king_bonus", def.king_bonus},
				{"queen_bonus", def.queen_bonus},
				{"royal", def.royal},
				{"count_as_type", def.count_as_type},
				{"count_as_count", def.count_as_count},
		});
	}
	return json{{"ok", true}, {"types", types}};
}

} // namespace ndh
