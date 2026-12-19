#include "ndh_engine.h"

#include <algorithm>
#include <array>
#include <initializer_list>
#include <iostream>
#include <string>
#include <utility>
#include <vector>

using namespace ndh;

namespace ndh {

struct EngineTestAccess {
	static PlayerState &player(Engine &engine, int index) {
		return engine.players_[index];
	}

	static std::array<std::vector<int>, 2> &discards(Engine &engine) {
		return engine.discard_piles_;
	}

	static std::vector<int> &deck(Engine &engine) {
		return engine.draw_pile_;
	}

	static void set_phase(Engine &engine, Phase phase) {
		engine.phase_ = phase;
	}

	static void set_sheriff(Engine &engine, int sheriff) {
		engine.sheriff_ = sheriff;
	}

	static void set_target(Engine &engine, int target) {
		engine.target_ = target;
	}

	static Offer &offer(Engine &engine) {
		return engine.offer_;
	}

	static PendingPayment &pending(Engine &engine) {
		return engine.pending_;
	}

	static void clear_log(Engine &engine) {
		engine.log_ = json::array();
	}

	static const json &log(Engine &engine) {
		return engine.log_;
	}

	static json scores(Engine &engine) {
		return engine.compute_scores();
	}

	static int type_total(Engine &engine, int type) {
		int total = 0;
		for (int i = 0; i < engine.player_count_; ++i) {
			total += engine.players_[i].hand[type];
			total += engine.players_[i].stand[type];
			total += engine.players_[i].bag[type];
		}
		for (int card : engine.draw_pile_) {
			if (card == type) {
				total++;
			}
		}
		for (const auto &pile : engine.discard_piles_) {
			for (int card : pile) {
				if (card == type) {
					total++;
				}
			}
		}
		return total;
	}
};

} // namespace ndh

static int g_checks = 0;
static int g_failures = 0;

#define CHECK(condition)                                                                       \
	do {                                                                                       \
		++g_checks;                                                                            \
		if (!(condition)) {                                                                    \
			++g_failures;                                                                      \
			std::cerr << "FAIL " << __FILE__ << ":" << __LINE__ << "  " #condition << "\n";     \
		}                                                                                      \
	} while (0)

#define CHECK_EQ(actual, expected)                                                             \
	do {                                                                                       \
		++g_checks;                                                                            \
		auto _actual = (actual);                                                               \
		auto _expected = (expected);                                                           \
		if (!(_actual == _expected)) {                                                         \
			++g_failures;                                                                      \
			std::cerr << "FAIL " << __FILE__ << ":" << __LINE__ << "  " #actual " == " #expected \
					  << " (got " << _actual << ", expected " << _expected << ")\n";       \
		}                                                                                      \
	} while (0)

static json zero_counts() {
	json result = json::array();
	for (int type = 0; type < kTypeCount; ++type) {
		result.push_back(0);
	}
	return result;
}

static json counts_json(std::initializer_list<std::pair<int, int>> values) {
	json result = zero_counts();
	for (const auto &entry : values) {
		result[entry.first] = entry.second;
	}
	return result;
}

static json players_json(int count) {
	json players = json::array();
	for (int i = 0; i < count; ++i) {
		players.push_back("P" + std::to_string(i));
	}
	return players;
}

static json start_game(Engine &engine, int count, int seed = 12345, int sheriff = 0) {
	return engine.start_game(json{
			{"players", players_json(count)},
			{"seed", seed},
			{"starting_sheriff", sheriff},
	});
}

static json start_game_options(Engine &engine, int count, bool use_royal_goods, int hand_size, int remove_random,
		int seed = 12345, int sheriff = 0, bool quick_game = false) {
	return engine.start_game(json{
			{"players", players_json(count)},
			{"seed", seed},
			{"starting_sheriff", sheriff},
			{"use_royal_goods", use_royal_goods},
			{"hand_size", hand_size},
			{"remove_random", remove_random},
			{"quick_game", quick_game},
	});
}

static int hand_total(const PlayerState &state) {
	int total = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		total += state.hand[type];
	}
	return total;
}

static json pick_counts(const PlayerState &state, int count) {
	json result = zero_counts();
	int remaining = count;
	for (int type = 0; type < kTypeCount && remaining > 0; ++type) {
		const int take = std::min(state.hand[type], remaining);
		result[type] = take;
		remaining -= take;
	}
	return result;
}

static int counts_sum(const json &counts) {
	int total = 0;
	for (const json &value : counts) {
		total += value.get<int>();
	}
	return total;
}

static int event_index(Engine &engine, const std::string &name) {
	const json &log = EngineTestAccess::log(engine);
	for (size_t i = 0; i < log.size(); ++i) {
		if (log[i].value("event", "") == name) {
			return static_cast<int>(i);
		}
	}
	return -1;
}

static bool expect_ok(const json &result, const std::string &label) {
	++g_checks;
	if (!result.value("ok", false)) {
		++g_failures;
		std::cerr << "FAIL " << label << ": " << result.value("error", "<no error>") << "\n";
		return false;
	}
	return true;
}

static void expect_fail(const json &result, const std::string &label) {
	++g_checks;
	if (result.value("ok", true)) {
		++g_failures;
		std::cerr << "FAIL " << label << " unexpectedly succeeded\n";
	}
}

static json view_of(Engine &engine, int viewer) {
	json view = engine.get_view(viewer);
	CHECK(view.value("ok", false));
	return view;
}

static json last_event(Engine &engine, const std::string &name) {
	const json &log = EngineTestAccess::log(engine);
	for (auto it = log.rbegin(); it != log.rend(); ++it) {
		if (it->value("event", "") == name) {
			return *it;
		}
	}
	return nullptr;
}

static int score_for(const json &scores, int player, const char *field) {
	for (const json &row : scores.at("scoreboard")) {
		if (row.value("player", -1) == player) {
			return row.value(field, -1);
		}
	}
	return -1;
}

static bool is_winner(const json &scores, int player) {
	for (const json &winner : scores.at("winners")) {
		if (winner.get<int>() == player) {
			return true;
		}
	}
	return false;
}

static void reset_for_inspection(Engine &engine, int player_count, int sheriff, int target) {
	EngineTestAccess::set_phase(engine, Phase::Inspection);
	EngineTestAccess::set_sheriff(engine, sheriff);
	EngineTestAccess::set_target(engine, -1);
	EngineTestAccess::offer(engine) = Offer{};
	EngineTestAccess::pending(engine) = PendingPayment{};
	EngineTestAccess::clear_log(engine);
	for (int player = 0; player < player_count; ++player) {
		PlayerState &state = EngineTestAccess::player(engine, player);
		state.bag.fill(0);
		state.stand.fill(0);
		state.gold = 50;
		state.bag_locked = false;
		state.declared = false;
		state.declared_type = -1;
		state.declared_count = 0;
		state.resolved = false;
		state.passed = false;
		state.inspected = false;
	}
	for (int player = 0; player < player_count; ++player) {
		if (player != sheriff && player != target) {
			PlayerState &state = EngineTestAccess::player(engine, player);
			state.resolved = true;
			state.bag_locked = true;
		}
	}
}

static void reset_stands_and_gold(Engine &engine, int player_count) {
	for (int player = 0; player < player_count; ++player) {
		PlayerState &state = EngineTestAccess::player(engine, player);
		state.stand.fill(0);
		state.gold = 0;
	}
	EngineTestAccess::pending(engine) = PendingPayment{};
}

static void test_setup() {
	const std::array<int, kTypeCount> expected_4p = {48, 36, 36, 24, 22, 21, 12, 5, 0, 0, 0, 0, 0, 0, 0};
	const std::array<int, kTypeCount> expected_3p = {48, 36, 0, 24, 18, 16, 9, 5, 0, 0, 0, 0, 0, 0, 0};
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game(engine, count, 77, 0), "start " + std::to_string(count) + "p");
		const int total_rounds = (count == 3) ? 9 : count * 2;
		json view = view_of(engine, 0);
		CHECK_EQ(view.value("phase", ""), std::string("market"));
		CHECK_EQ(view.value("round", 0), 1);
		CHECK_EQ(view.value("total_rounds", 0), total_rounds);
		CHECK_EQ(view.value("sheriff", -1), 0);
		CHECK_EQ(view.value("player_count", 0), count);
		CHECK_EQ(view.at("market").value("current", -1), 1);
		CHECK_EQ(view.at("market").at("queue").size(), static_cast<size_t>(count - 1));
		CHECK_EQ(view.value("deck_count", -1), count == 3 ? 128 : (count == 4 ? 170 : 164));
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(EngineTestAccess::player(engine, player).gold, 50);
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 6);
		}
		const std::array<int, kTypeCount> &expected = (count == 3) ? expected_3p : expected_4p;
		for (int type = 0; type < kTypeCount; ++type) {
			CHECK_EQ(EngineTestAccess::type_total(engine, type), expected[type]);
		}
		CHECK(view.at("players").at(0).contains("hand"));
		CHECK(view.at("players").at(0).at("hand").is_array());
		CHECK(view.at("players").at(1).at("hand").is_null());
		CHECK_EQ(view.at("players").at(0).at("hand").size(), static_cast<size_t>(kTypeCount));
		CHECK_EQ(view.at("players").at(0).at("stand").size(), static_cast<size_t>(kTypeCount));
		CHECK_EQ(view.at("players").at(0).at("contraband").size(), static_cast<size_t>(kTypeCount));
		CHECK_EQ(view.at("players").at(0).at("legal").size(), static_cast<size_t>(4));
		CHECK_EQ(view.at("options").size(), static_cast<size_t>(4));
		CHECK_EQ(view.at("options").value("use_royal_goods", true), false);
		CHECK_EQ(view.at("options").value("hand_size", 0), 6);
		CHECK_EQ(view.at("options").value("remove_random", -1), 0);
		CHECK_EQ(view.at("options").value("quick_game", true), false);
	}

	Engine too_few;
	expect_fail(start_game(too_few, 2), "2p start");
	Engine too_many;
	expect_fail(start_game(too_many, 6), "6p start");
}

static void test_market_action() {
	Engine engine;
	expect_ok(start_game(engine, 3, 10, 0), "start market test");

	EngineTestAccess::discards(engine)[0] = {CHICKEN, CROSSBOW};
	EngineTestAccess::discards(engine)[1] = {SILK, CHEESE};
	PlayerState &player = EngineTestAccess::player(engine, 1);
	player.hand.fill(0);
	player.hand[APPLE] = 3;
	player.hand[MEAD] = 1;
	player.hand[CHICKEN] = 2;

	// The Sheriff has no market turn.
	expect_fail(engine.apply_action(0, json{
			{"type", "market"}, {"set_aside", zero_counts()}, {"take_pile_0", 0}, {"take_pile_1", 0}, {"discard_pile", 0}}),
			"sheriff market action");
	// Cannot draw more cards than set aside.
	expect_fail(engine.apply_action(1, json{
			{"type", "market"}, {"set_aside", zero_counts()}, {"take_pile_0", 1}, {"take_pile_1", 0}, {"discard_pile", 0}}),
			"market draw without set aside");
	expect_fail(engine.apply_action(1, json{
			{"type", "market"}, {"set_aside", counts_json({{APPLE, 1}})}, {"take_pile_0", 1}, {"take_pile_1", 1}, {"discard_pile", 0}}),
			"market draw more than set aside");

	json result = engine.apply_action(1, json{
			{"type", "market"},
			{"set_aside", counts_json({{APPLE, 1}})},
			{"take_pile_0", 1},
			{"take_pile_1", 0},
			{"discard_pile", 1},
	});
	expect_ok(result, "valid market action");
	CHECK_EQ(player.hand[APPLE], 2);
	CHECK_EQ(player.hand[MEAD], 1);
	CHECK_EQ(player.hand[CHICKEN], 2);
	CHECK_EQ(player.hand[CROSSBOW], 1);
	CHECK_EQ(EngineTestAccess::discards(engine)[0].size(), 1);
	CHECK_EQ(EngineTestAccess::discards(engine)[1].size(), 3);
	CHECK_EQ(EngineTestAccess::discards(engine)[1].back(), APPLE);
	json view = view_of(engine, 0);
	CHECK_EQ(view.at("market").value("current", -1), 2);
	CHECK(view.at("players").at(1).at("hand").is_null());
	json own_view = view_of(engine, 1);
	CHECK_EQ(own_view.at("players").at(1).at("hand").at(APPLE).get<int>(), 2);
	CHECK_EQ(own_view.at("players").at(1).at("hand").at(CROSSBOW).get<int>(), 1);
	json log = last_event(engine, "market_draw");
	CHECK(log.is_object());
	CHECK_EQ(log.value("player", -1), 1);
	CHECK_EQ(log.at("took_discard").size(), 1);
	CHECK_EQ(log.at("took_discard").at(0).get<int>(), CROSSBOW);
	CHECK_EQ(log.value("from_deck", -1), 0);

	// The second merchant passing moves the game into the load phase.
	expect_ok(engine.apply_action(2, json{
			{"type", "market"}, {"set_aside", zero_counts()}, {"take_pile_0", 0}, {"take_pile_1", 0}, {"discard_pile", 0}}),
			"second market pass");
	CHECK_EQ(hand_total(EngineTestAccess::player(engine, 2)), 6);
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("load"));
}

static int first_owned_type(const PlayerState &player) {
	for (int type = 0; type < kTypeCount; ++type) {
		if (player.hand[type] > 0) {
			return type;
		}
	}
	return -1;
}

static void test_round_flow() {
	Engine engine;
	expect_ok(start_game(engine, 3, 123, 0), "start flow test");

	EngineTestAccess::set_phase(engine, Phase::Market);
	EngineTestAccess::set_sheriff(engine, 0);
	EngineTestAccess::set_target(engine, -1);
	EngineTestAccess::offer(engine) = Offer{};
	EngineTestAccess::pending(engine) = PendingPayment{};
	// Rebuild queues for the manual state.
	EngineTestAccess::player(engine, 0).bag.fill(0);
	for (int player = 0; player < 3; ++player) {
		PlayerState &state = EngineTestAccess::player(engine, player);
		state.bag.fill(0);
		state.bag_locked = false;
		state.declared = false;
		state.declared_type = -1;
		state.declared_count = 0;
		state.resolved = false;
		state.passed = false;
		state.inspected = false;
	}
	// Put a fresh, complete set of hands in place, and reset market/discard state.
	EngineTestAccess::deck(engine).clear();
	EngineTestAccess::discards(engine)[0].clear();
	EngineTestAccess::discards(engine)[1].clear();
	for (int player = 0; player < 3; ++player) {
		EngineTestAccess::player(engine, player).hand.fill(0);
		EngineTestAccess::player(engine, player).hand[APPLE] = 3;
		EngineTestAccess::player(engine, player).hand[MEAD] = 2;
		EngineTestAccess::player(engine, player).hand[CHICKEN] = 1;
	}
	EngineTestAccess::deck(engine) = {APPLE, APPLE, APPLE, APPLE, APPLE, APPLE, APPLE, APPLE};

	expect_ok(engine.apply_action(1, json{{"type", "market"}, {"set_aside", zero_counts()}, {"discard_pile", 0}}), "flow market 1");
	expect_ok(engine.apply_action(2, json{{"type", "market"}, {"set_aside", zero_counts()}, {"discard_pile", 0}}), "flow market 2");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("load"));

	const int loaded_1 = first_owned_type(EngineTestAccess::player(engine, 1));
	const int loaded_2 = first_owned_type(EngineTestAccess::player(engine, 2));
	CHECK(loaded_1 >= 0 && loaded_2 >= 0);
	expect_ok(engine.apply_action(1, json{{"type", "load_bag"}, {"cards", counts_json({{loaded_1, 1}})}}), "flow load 1");
	expect_ok(engine.apply_action(2, json{{"type", "load_bag"}, {"cards", counts_json({{loaded_2, 1}})}}), "flow load 2");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("declaration"));
	CHECK_EQ(view_of(engine, 0).at("declaration").value("current", -1), 1);
	expect_ok(engine.apply_action(1, json{{"type", "declare"}, {"goods", APPLE}, {"count", 1}}), "flow declare 1");
	expect_ok(engine.apply_action(2, json{{"type", "declare"}, {"goods", APPLE}, {"count", 1}}), "flow declare 2");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("inspection"));

	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "flow select 1");
	expect_ok(engine.apply_action(0, json{{"type", "pass"}}), "flow pass 1");
	CHECK_EQ(view_of(engine, 0).at("inspection").value("target", -1), -1);
	CHECK_EQ(view_of(engine, 0).at("inspection").at("unresolved").size(), 1);
	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 2}}), "flow select 2");
	expect_ok(engine.apply_action(0, json{{"type", "pass"}}), "flow pass 2");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("round_end"));

	PlayerState &p1 = EngineTestAccess::player(engine, 1);
	PlayerState &p2 = EngineTestAccess::player(engine, 2);
	if (loaded_1 <= CHICKEN) {
		CHECK_EQ(p1.stand[loaded_1], 1);
	} else {
		CHECK_EQ(p1.stand[loaded_1], 1);
	}
	CHECK_EQ(EngineTestAccess::player(engine, 1).resolved, true);
	CHECK_EQ(EngineTestAccess::player(engine, 2).resolved, true);
	CHECK_EQ(EngineTestAccess::player(engine, 1).passed, true);
	CHECK_EQ(EngineTestAccess::player(engine, 2).passed, true);
	CHECK_EQ(p1.bag[loaded_1], 0);
	CHECK_EQ(p2.bag[loaded_2], 0);

	expect_ok(engine.apply_action(0, json{{"type", "end_round"}}), "flow end round");
	json view = view_of(engine, 0);
	CHECK_EQ(view.value("round", 0), 2);
	CHECK_EQ(view.value("sheriff", -1), 1);
	CHECK_EQ(view.value("phase", ""), std::string("market"));
	CHECK_EQ(view.at("market").value("current", -1), 2);
	for (int player = 0; player < 3; ++player) {
		PlayerState &state = EngineTestAccess::player(engine, player);
		CHECK_EQ(hand_total(state), 6);
	}
}

static void test_inspection_truth_and_debt() {
	Engine engine;
	expect_ok(start_game(engine, 3, 555, 0), "start truth test");
	reset_for_inspection(engine, 3, 0, 1);
	PlayerState &merchant = EngineTestAccess::player(engine, 1);
	PlayerState &sheriff = EngineTestAccess::player(engine, 0);
	merchant.bag = Counts{};
	merchant.bag[APPLE] = 2;
	merchant.bag_locked = true;
	merchant.declared = true;
	merchant.declared_type = APPLE;
	merchant.declared_count = 2;
	merchant.resolved = false;
	merchant.gold = 50;
	merchant.stand.fill(0);
	sheriff.gold = 50;
	sheriff.stand.fill(0);

	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "truth select");
	expect_ok(engine.apply_action(0, json{{"type", "inspect"}, {"discard_pile", 0}}), "truth inspect");
	CHECK_EQ(EngineTestAccess::player(engine, 0).gold, 46);
	CHECK_EQ(EngineTestAccess::player(engine, 1).gold, 54);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[APPLE], 2);
	CHECK_EQ(EngineTestAccess::player(engine, 1).resolved, true);
	CHECK_EQ(EngineTestAccess::player(engine, 1).inspected, true);
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("round_end"));
	json event = last_event(engine, "bag_inspected");
	CHECK(event.is_object());
	CHECK_EQ(event.value("truthful", false), true);
	CHECK_EQ(event.value("compensation", -1), 4);

	// Same truthful inspection, but the Sheriff cannot cover the compensation.
	Engine broke;
	expect_ok(start_game(broke, 3, 556, 0), "start broke test");
	reset_for_inspection(broke, 3, 0, 1);
	PlayerState &broke_merchant = EngineTestAccess::player(broke, 1);
	PlayerState &broke_sheriff = EngineTestAccess::player(broke, 0);
	broke_merchant.bag = Counts{};
	broke_merchant.bag[APPLE] = 2;
	broke_merchant.bag_locked = true;
	broke_merchant.declared = true;
	broke_merchant.declared_type = APPLE;
	broke_merchant.declared_count = 2;
	broke_merchant.resolved = false;
	broke_merchant.gold = 50;
	broke_merchant.stand.fill(0);
	broke_sheriff.gold = 1;
	broke_sheriff.stand.fill(0);
	broke_sheriff.stand[APPLE] = 2;
	expect_ok(broke.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "broke select");
	expect_ok(broke.apply_action(0, json{{"type", "inspect"}, {"discard_pile", 0}}), "broke inspect");
	CHECK_EQ(broke_sheriff.gold, 0);
	CHECK_EQ(broke_merchant.gold, 51);
	CHECK(EngineTestAccess::pending(broke).active);
	CHECK_EQ(EngineTestAccess::pending(broke).remaining, 3);
	CHECK_EQ(EngineTestAccess::pending(broke).debtor, 0);
	CHECK_EQ(EngineTestAccess::pending(broke).creditor, 1);
	CHECK_EQ(view_of(broke, 0).value("phase", ""), std::string("round_end"));
	expect_fail(broke.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 2}})}}), "wrong player pays debt");
	expect_fail(broke.apply_action(0, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}})}}), "underpayment with goods");
	expect_fail(broke.apply_action(0, json{{"type", "pay_debt"}, {"goods", json::array({1, 2})}}), "malformed goods");
	expect_ok(broke.apply_action(0, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 2}})}}), "pay debt with goods");
	CHECK(!EngineTestAccess::pending(broke).active);
	CHECK_EQ(EngineTestAccess::player(broke, 1).stand[APPLE], 4);
	CHECK_EQ(EngineTestAccess::player(broke, 0).stand[APPLE], 0);
	json debt_paid = last_event(broke, "debt_paid");
	CHECK(debt_paid.is_object());
	CHECK_EQ(debt_paid.value("from", -1), 0);
}

static void test_inspection_lie() {
	Engine engine;
	expect_ok(start_game(engine, 3, 777, 0), "start lie test");
	reset_for_inspection(engine, 3, 0, 1);
	PlayerState &merchant = EngineTestAccess::player(engine, 1);
	PlayerState &sheriff = EngineTestAccess::player(engine, 0);
	merchant.bag.fill(0);
	merchant.bag[APPLE] = 1;
	merchant.bag[CHEESE] = 1;
	merchant.bag[MEAD] = 2;
	merchant.bag_locked = true;
	merchant.declared = true;
	merchant.declared_type = APPLE;
	merchant.declared_count = 4;
	merchant.resolved = false;
	merchant.gold = 50;
	merchant.stand.fill(0);
	sheriff.gold = 50;
	sheriff.stand.fill(0);
	const size_t before_pile = EngineTestAccess::discards(engine)[0].size();

	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "lie select");
	expect_ok(engine.apply_action(0, json{{"type", "inspect"}, {"discard_pile", 0}}), "lie inspect");
	CHECK_EQ(EngineTestAccess::player(engine, 1).gold, 40);
	CHECK_EQ(EngineTestAccess::player(engine, 0).gold, 60);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[APPLE], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[CHEESE], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[MEAD], 0);
	CHECK_EQ(EngineTestAccess::discards(engine)[0].size(), before_pile + 3);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[PEPPER] + EngineTestAccess::player(engine, 0).stand[MEAD] +
					 EngineTestAccess::player(engine, 0).stand[SILK] + EngineTestAccess::player(engine, 0).stand[CROSSBOW],
			 0);
	json event = last_event(engine, "bag_inspected");
	CHECK(event.is_object());
	CHECK_EQ(event.value("truthful", true), false);
	CHECK_EQ(event.value("fine", -1), 10);
}

static void test_bribe_and_pass() {
	Engine engine;
	expect_ok(start_game(engine, 3, 888, 0), "start bribe test");
	reset_for_inspection(engine, 3, 0, 1);
	PlayerState &merchant = EngineTestAccess::player(engine, 1);
	PlayerState &sheriff = EngineTestAccess::player(engine, 0);
	merchant.gold = 20;
	merchant.stand.fill(0);
	merchant.stand[APPLE] = 1;
	merchant.stand[CROSSBOW] = 1;
	merchant.bag.fill(0);
	merchant.bag[MEAD] = 1;
	merchant.bag[SILK] = 1;
	merchant.bag[CHICKEN] = 2;
	merchant.bag_locked = true;
	merchant.declared = true;
	merchant.declared_type = CHICKEN;
	merchant.declared_count = 4;
	merchant.resolved = false;
	sheriff.gold = 30;
	sheriff.stand.fill(0);

	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "bribe select");
	expect_fail(engine.apply_action(0, json{{"type", "accept_offer"}}), "accept without offer");
	expect_fail(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 100}, {"stand_goods", zero_counts()}, {"bag_goods", zero_counts()}}),
			"offer more gold than held");
	expect_fail(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 0}, {"stand_goods", counts_json({{BREAD, 1}})}, {"bag_goods", zero_counts()}}),
			"offer goods not in stand");
	expect_fail(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 0}, {"stand_goods", zero_counts()}, {"bag_goods", counts_json({{SILK, 3}, {PEPPER, 2}})}}),
			"offer too many bag cards");
	expect_ok(engine.apply_action(1, json{
			{"type", "offer"},
			{"gold", 3},
			{"stand_goods", counts_json({{APPLE, 1}})},
			{"bag_goods", counts_json({{SILK, 1}, {PEPPER, 1}})},
	}), "valid offer");
	CHECK(EngineTestAccess::offer(engine).active);
	CHECK_EQ(EngineTestAccess::offer(engine).gold, 3);
	expect_ok(engine.apply_action(0, json{{"type", "accept_offer"}}), "accept offer");

	CHECK_EQ(EngineTestAccess::player(engine, 1).gold, 17);
	CHECK_EQ(EngineTestAccess::player(engine, 0).gold, 33);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[APPLE], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[CROSSBOW], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[MEAD], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[CHICKEN], 2);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[APPLE], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[SILK], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[PEPPER], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 1).passed, true);
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("round_end"));
	json passed = last_event(engine, "bag_passed");
	CHECK(passed.is_object());
	CHECK_EQ(passed.value("bribed", false), true);
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").at(SILK).get<int>(), 1);
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").at(PEPPER).get<int>(), 0);
	json public_view = view_of(engine, 2);
	CHECK(public_view.at("players").at(1).at("stand").is_null());
	CHECK_EQ(public_view.at("players").at(1).at("contraband_count").get<int>(), 2);
	CHECK_EQ(public_view.at("players").at(0).at("legal").at(0).get<int>(), 1);
	CHECK_EQ(public_view.at("players").at(0).at("contraband_count").get<int>(), 1);

	// Passing without an inspection reveals legal goods but keeps contraband types hidden.
	Engine pass_engine;
	expect_ok(start_game(pass_engine, 3, 889, 0), "start pass test");
	reset_for_inspection(pass_engine, 3, 0, 1);
	PlayerState &pass_merchant = EngineTestAccess::player(pass_engine, 1);
	pass_merchant.bag.fill(0);
	pass_merchant.bag[APPLE] = 2;
	pass_merchant.bag[PEPPER] = 1;
	pass_merchant.bag[CHEESE] = 1;
	pass_merchant.bag_locked = true;
	pass_merchant.declared = true;
	pass_merchant.declared_type = APPLE;
	pass_merchant.declared_count = 4;
	pass_merchant.resolved = false;
	expect_ok(pass_engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "pass select");
	expect_ok(pass_engine.apply_action(0, json{{"type", "pass"}}), "pass without inspection");
	CHECK_EQ(EngineTestAccess::player(pass_engine, 1).gold, 50);
	CHECK_EQ(EngineTestAccess::player(pass_engine, 1).stand[APPLE], 2);
	CHECK_EQ(EngineTestAccess::player(pass_engine, 1).stand[CHEESE], 1);
	CHECK_EQ(EngineTestAccess::player(pass_engine, 1).stand[PEPPER], 1);
	CHECK_EQ(EngineTestAccess::player(pass_engine, 1).passed, true);
	json passed_event = last_event(pass_engine, "bag_passed");
	CHECK(passed_event.is_object());
	CHECK_EQ(passed_event.value("bribed", true), false);
	CHECK_EQ(passed_event.at("revealed_legal").at(APPLE).get<int>(), 2);
	CHECK_EQ(passed_event.at("revealed_legal").at(CHEESE).get<int>(), 1);
	CHECK_EQ(passed_event.value("revealed_contraband_count", -1), 1);
}

static void test_pay_debt_rules() {
	Engine engine;
	expect_ok(start_game(engine, 3, 901, 0), "start pay debt test");
	EngineTestAccess::set_phase(engine, Phase::RoundEnd);
	PlayerState &debtor = EngineTestAccess::player(engine, 1);
	PlayerState &creditor = EngineTestAccess::player(engine, 0);
	debtor.stand.fill(0);
	debtor.stand[APPLE] = 1;
	debtor.stand[CHICKEN] = 2;
	debtor.stand[PEPPER] = 1;
	creditor.stand.fill(0);
	EngineTestAccess::pending(engine) = PendingPayment{};
	EngineTestAccess::pending(engine).active = true;
	EngineTestAccess::pending(engine).debtor = 1;
	EngineTestAccess::pending(engine).creditor = 0;
	EngineTestAccess::pending(engine).remaining = 5;
	EngineTestAccess::pending(engine).purpose = PaymentPurpose::InspectionFine;

	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}})}}), "short legal payment");
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{CHICKEN, 1}, {PEPPER, 1}})}}), "contraband while legal sufficient");
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{PEPPER, 1}})}}), "contraband instead of legal");
	expect_ok(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {CHICKEN, 1}})}}), "legal payment");
	CHECK(!EngineTestAccess::pending(engine).active);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[APPLE], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[CHICKEN], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[APPLE], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[CHICKEN], 1);

	// Not enough legal value: all legal goods plus enough contraband.
	debtor.stand.fill(0);
	debtor.stand[APPLE] = 1;
	debtor.stand[PEPPER] = 1;
	debtor.stand[SILK] = 1;
	creditor.stand.fill(0);
	EngineTestAccess::pending(engine) = PendingPayment{};
	EngineTestAccess::pending(engine).active = true;
	EngineTestAccess::pending(engine).debtor = 1;
	EngineTestAccess::pending(engine).creditor = 0;
	EngineTestAccess::pending(engine).remaining = 10;
	EngineTestAccess::pending(engine).purpose = PaymentPurpose::InspectionFine;
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{SILK, 1}})}}), "skip all legal goods");
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {PEPPER, 1}})}}), "insufficient contraband");
	expect_ok(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {SILK, 1}})}}), "legal plus contraband");
	CHECK(!EngineTestAccess::pending(engine).active);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[APPLE], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[SILK], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[PEPPER], 1);

	// Even all goods cannot cover the debt: hand over everything, remainder is waived.
	debtor.stand.fill(0);
	debtor.stand[APPLE] = 1;
	debtor.stand[SILK] = 1;
	creditor.stand.fill(0);
	EngineTestAccess::pending(engine) = PendingPayment{};
	EngineTestAccess::pending(engine).active = true;
	EngineTestAccess::pending(engine).debtor = 1;
	EngineTestAccess::pending(engine).creditor = 0;
	EngineTestAccess::pending(engine).remaining = 100;
	EngineTestAccess::pending(engine).purpose = PaymentPurpose::InspectionFine;
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}})}}), "partial legal with huge debt");
	expect_ok(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {SILK, 1}})}}), "hand over everything");
	CHECK(!EngineTestAccess::pending(engine).active);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[APPLE], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 1).stand[SILK], 0);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[APPLE], 1);
	CHECK_EQ(EngineTestAccess::player(engine, 0).stand[SILK], 1);
}

static void test_optional_config() {
	// Defaults.
	Engine defaults;
	expect_ok(start_game(defaults, 3, 42, 0), "start default options");
	json view = view_of(defaults, 0);
	CHECK(view.contains("options"));
	CHECK_EQ(view.at("options").size(), static_cast<size_t>(4));
	CHECK_EQ(view.at("options").value("use_royal_goods", true), false);
	CHECK_EQ(view.at("options").value("hand_size", 0), 6);
	CHECK_EQ(view.at("options").value("remove_random", -1), 0);
	CHECK_EQ(view.at("options").value("quick_game", true), false);
	json start_event = last_event(defaults, "game_start");
	CHECK(start_event.is_object());
	CHECK(start_event.contains("options"));
	CHECK_EQ(start_event.at("options").value("use_royal_goods", true), false);
	CHECK_EQ(start_event.at("options").value("hand_size", 0), 6);
	CHECK_EQ(start_event.at("options").value("remove_random", -1), 0);
	CHECK_EQ(start_event.at("options").value("quick_game", true), false);
	CHECK(last_event(defaults, "random_remove").is_null());

	// Invalid option values are rejected before a game starts.
	Engine invalid;
	const json people = players_json(3);
	auto expect_bad = [&](const json &extra, const char *label) {
		json config = {{"players", people}, {"seed", 1}};
		for (auto it = extra.begin(); it != extra.end(); ++it) {
			config[it.key()] = it.value();
		}
		expect_fail(invalid.start_game(config), label);
		CHECK_EQ(invalid.is_started(), false);
	};
	expect_bad(json{{"use_royal_goods", 1}}, "non-bool use_royal_goods");
	expect_bad(json{{"use_royal_goods", "true"}}, "string use_royal_goods");
	expect_bad(json{{"use_royal_goods", nullptr}}, "null use_royal_goods");
	expect_bad(json{{"hand_size", 5}}, "hand_size 5");
	expect_bad(json{{"hand_size", 8}}, "hand_size 8");
	expect_bad(json{{"hand_size", 6.5}}, "hand_size float");
	expect_bad(json{{"hand_size", "7"}}, "hand_size string");
	expect_bad(json{{"hand_size", true}}, "hand_size bool");
	expect_bad(json{{"remove_random", 1}}, "remove_random 1");
	expect_bad(json{{"remove_random", 5}}, "remove_random 5");
	expect_bad(json{{"remove_random", -10}}, "remove_random -10");
	expect_bad(json{{"remove_random", "10"}}, "remove_random string");
	expect_bad(json{{"remove_random", 10.0}}, "remove_random float");
	expect_bad(json{{"quick_game", 2}}, "quick_game 2");
	expect_bad(json{{"quick_game", -1}}, "quick_game -1");
	expect_bad(json{{"quick_game", 0.5}}, "quick_game float");
	expect_bad(json{{"quick_game", 1.0}}, "quick_game integral float");
	expect_bad(json{{"quick_game", "true"}}, "quick_game string");
	expect_bad(json{{"quick_game", "1"}}, "quick_game numeric string");
	expect_bad(json{{"quick_game", nullptr}}, "quick_game null");
	expect_bad(json{{"quick_game", json::array({true})}}, "quick_game array");
	expect_bad(json{{"quick_game", json{{"value", true}}}}, "quick_game object");

	// The engine is still usable after rejected configs.
	expect_ok(start_game_options(invalid, 3, false, 6, 0, 11, 0), "start after rejected options");

	// remove_random accepts booleans as aliases for 10 / 0.
	Engine bool_true;
	expect_ok(bool_true.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"remove_random", true}}),
			"remove_random true");
	CHECK_EQ(view_of(bool_true, 0).value("deck_count", -1), 118);
	CHECK_EQ(view_of(bool_true, 0).at("options").value("remove_random", 0), 10);
	CHECK_EQ(last_event(bool_true, "random_remove").value("count", -1), 10);

	Engine bool_false;
	expect_ok(bool_false.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"remove_random", false}}),
			"remove_random false");
	CHECK_EQ(view_of(bool_false, 0).value("deck_count", -1), 128);
	CHECK_EQ(view_of(bool_false, 0).at("options").value("remove_random", -1), 0);
	CHECK(last_event(bool_false, "random_remove").is_null());

	// int 0 and int 10 behave like the default and the boolean alias.
	Engine int_zero;
	expect_ok(start_game_options(int_zero, 3, false, 6, 0, 1, 0), "remove_random 0");
	CHECK_EQ(view_of(int_zero, 0).value("deck_count", -1), 128);
	Engine int_ten;
	expect_ok(start_game_options(int_ten, 3, false, 6, 10, 1, 0), "remove_random 10");
	CHECK_EQ(view_of(int_ten, 0).value("deck_count", -1), 118);
}

static void test_royal_deck() {
	const std::array<int, kTypeCount> base_4p = {48, 36, 36, 24, 22, 21, 12, 5, 0, 0, 0, 0, 0, 0, 0};
	const std::array<int, kTypeCount> base_3p = {48, 36, 0, 24, 18, 16, 9, 5, 0, 0, 0, 0, 0, 0, 0};
	const std::array<int, 7> royal_4p = {2, 2, 2, 1, 2, 1, 2};
	const std::array<int, 7> royal_3p = {2, 1, 2, 0, 0, 0, 1};
	const int royal_ids[7] = {GREEN_APPLE, GOLDEN_APPLE, GOUDA_CHEESE, BLEU_CHEESE, RYE_BREAD, PUMPERNICKEL_BREAD, ROYAL_ROOSTER};

	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game_options(engine, count, true, 6, 0, 600 + count, 0),
				"start royal deck " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		const int base_total = (count == 3) ? 156 : 204;
		const int royal_total = (count == 3) ? 6 : 12;
		const int built = base_total + royal_total;
		CHECK_EQ(view.value("deck_count", -1), built - (count * 6 + 10));
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		CHECK_EQ(view.at("options").value("use_royal_goods", false), true);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 6);
		}
		const std::array<int, kTypeCount> &base = (count == 3) ? base_3p : base_4p;
		const std::array<int, 7> &royal = (count == 3) ? royal_3p : royal_4p;
		int total_in_play = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			const int expected = base[type] + (type >= GREEN_APPLE ? royal[type - GREEN_APPLE] : 0);
			CHECK_EQ(EngineTestAccess::type_total(engine, type), expected);
			total_in_play += expected;
		}
		CHECK_EQ(total_in_play, built);
		for (int index = 0; index < 7; ++index) {
			CHECK_EQ(EngineTestAccess::type_total(engine, royal_ids[index]), royal[index]);
			CHECK_EQ(kCardDefs[royal_ids[index]].count_3p, royal_3p[index]);
			CHECK_EQ(kCardDefs[royal_ids[index]].count_4p, royal_4p[index]);
			CHECK_EQ(kCardDefs[royal_ids[index]].royal, true);
			CHECK_EQ(kCardDefs[royal_ids[index]].legal, false);
		}
		// Base goods keep their original 3-player removal rules.
		if (count == 3) {
			CHECK_EQ(EngineTestAccess::type_total(engine, BREAD), 0);
			CHECK_EQ(EngineTestAccess::type_total(engine, PEPPER), 18);
			CHECK_EQ(EngineTestAccess::type_total(engine, MEAD), 16);
			CHECK_EQ(EngineTestAccess::type_total(engine, SILK), 9);
			CHECK_EQ(EngineTestAccess::type_total(engine, CROSSBOW), 5);
		}
	}

	// Royal Goods stay out of the deck unless enabled.
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game(engine, count, 610 + count, 0), "start no-royal deck " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		const int base_total = (count == 3) ? 156 : 204;
		int total_in_play = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			const int total = EngineTestAccess::type_total(engine, type);
			if (type >= GREEN_APPLE) {
				CHECK_EQ(total, 0);
			}
			total_in_play += total;
		}
		CHECK_EQ(total_in_play, base_total);
		CHECK_EQ(view.value("deck_count", -1), base_total - (count * 6 + 10));
		CHECK_EQ(view.at("options").value("use_royal_goods", true), false);
		CHECK(last_event(engine, "random_remove").is_null());
	}

	// remove_random=10 removes ten hidden cards after the shuffle and before
	// opening hands/discard piles are dealt.
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game_options(engine, count, true, 6, 10, 620 + count, 0),
				"start royal remove_random " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		const int built = (count == 3) ? 162 : 216;
		CHECK_EQ(view.value("deck_count", -1), built - 10 - (count * 6 + 10));
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 6);
		}
		int total_in_play = 0;
		for (int type = 0; type < kTypeCount; ++type) {
			total_in_play += EngineTestAccess::type_total(engine, type);
		}
		CHECK_EQ(total_in_play, built - 10);
		json remove_event = last_event(engine, "random_remove");
		CHECK(remove_event.is_object());
		CHECK_EQ(remove_event.value("count", -1), 10);
		CHECK_EQ(remove_event.size(), static_cast<size_t>(2));
		CHECK(!remove_event.contains("cards"));
		CHECK(!remove_event.contains("removed"));
		CHECK(!remove_event.contains("types"));
		CHECK(!remove_event.contains("goods"));
		CHECK(event_index(engine, "game_start") >= 0);
		CHECK(event_index(engine, "game_start") < event_index(engine, "random_remove"));
		CHECK(event_index(engine, "random_remove") < event_index(engine, "round_start"));
	}

	// remove_random works independently from Royal Goods.
	Engine base_remove;
	expect_ok(start_game_options(base_remove, 4, false, 6, 10, 630, 0), "start base remove_random");
	json base_view = view_of(base_remove, 0);
	CHECK_EQ(base_view.value("deck_count", -1), 204 - 10 - 34);
	CHECK_EQ(base_view.at("options").value("remove_random", 0), 10);
	CHECK_EQ(base_view.at("options").value("use_royal_goods", true), false);
	int base_in_play = 0;
	for (int type = 0; type < kTypeCount; ++type) {
		base_in_play += EngineTestAccess::type_total(base_remove, type);
	}
	CHECK_EQ(base_in_play, 204 - 10);
}

static void test_hand_size_seven() {
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game_options(engine, count, false, 7, 0, 700 + count, 0),
				"start hand_size 7 " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		CHECK_EQ(view.at("options").value("hand_size", 0), 7);
		const int base_total = (count == 3) ? 156 : 204;
		CHECK_EQ(view.value("deck_count", -1), base_total - count * 7 - 10);
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 7);
		}
	}

	// A 7-card hand still sets aside at most five cards in the market.
	Engine engine;
	expect_ok(start_game_options(engine, 3, false, 7, 0, 710, 0), "start hand_size 7 flow");
	json view = view_of(engine, 1);
	CHECK_EQ(view.at("players").at(1).value("hand_count", -1), 7);
	PlayerState &p1 = EngineTestAccess::player(engine, 1);
	PlayerState &p2 = EngineTestAccess::player(engine, 2);
	json six = pick_counts(p1, 6);
	CHECK_EQ(counts_sum(six), 6);
	expect_fail(engine.apply_action(1, json{{"type", "market"}, {"set_aside", six}, {"discard_pile", 0}}),
			"set aside six cards with hand_size 7");

	json five = pick_counts(p1, 5);
	CHECK_EQ(counts_sum(five), 5);
	const int deck_before = static_cast<int>(EngineTestAccess::deck(engine).size());
	expect_ok(engine.apply_action(1, json{
			{"type", "market"}, {"set_aside", five}, {"take_pile_0", 0}, {"take_pile_1", 0}, {"discard_pile", 0}}),
			"set aside five cards with hand_size 7");
	CHECK_EQ(hand_total(p1), 7);
	CHECK_EQ(static_cast<int>(EngineTestAccess::deck(engine).size()), deck_before - 5);
	CHECK_EQ(EngineTestAccess::discards(engine)[0].size(), 5 + 5);
	json own = view_of(engine, 1);
	CHECK_EQ(own.at("players").at(1).value("hand_count", -1), 7);
	CHECK_EQ(own.at("players").at(1).at("hand").size(), static_cast<size_t>(kTypeCount));

	expect_ok(engine.apply_action(2, json{
			{"type", "market"}, {"set_aside", zero_counts()}, {"take_pile_0", 0}, {"take_pile_1", 0}, {"discard_pile", 0}}),
			"second market pass with hand_size 7");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("load"));

	const int loaded_1 = first_owned_type(p1);
	const int loaded_2 = first_owned_type(p2);
	CHECK(loaded_1 >= 0 && loaded_2 >= 0);
	expect_ok(engine.apply_action(1, json{{"type", "load_bag"}, {"cards", counts_json({{loaded_1, 1}})}}),
			"load 1 with hand_size 7");
	expect_ok(engine.apply_action(2, json{{"type", "load_bag"}, {"cards", counts_json({{loaded_2, 1}})}}),
			"load 2 with hand_size 7");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("declaration"));
	expect_ok(engine.apply_action(1, json{{"type", "declare"}, {"goods", APPLE}, {"count", 1}}),
			"declare 1 with hand_size 7");
	expect_ok(engine.apply_action(2, json{{"type", "declare"}, {"goods", APPLE}, {"count", 1}}),
			"declare 2 with hand_size 7");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("inspection"));
	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "select 1 with hand_size 7");
	expect_ok(engine.apply_action(0, json{{"type", "pass"}}), "pass 1 with hand_size 7");
	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 2}}), "select 2 with hand_size 7");
	expect_ok(engine.apply_action(0, json{{"type", "pass"}}), "pass 2 with hand_size 7");
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("round_end"));
	CHECK_EQ(hand_total(EngineTestAccess::player(engine, 0)), 7);
	CHECK_EQ(hand_total(p1), 6);
	CHECK_EQ(hand_total(p2), 6);
	expect_ok(engine.apply_action(0, json{{"type", "end_round"}}), "end round with hand_size 7");
	json next = view_of(engine, 0);
	CHECK_EQ(next.value("round", 0), 2);
	CHECK_EQ(next.value("phase", ""), std::string("market"));
	json draw_event = last_event(engine, "round_draw");
	CHECK(draw_event.is_object());
	CHECK_EQ(draw_event.at("draws").size(), static_cast<size_t>(3));
	CHECK_EQ(draw_event.at("draws").at(0).get<int>(), 0);
	CHECK_EQ(draw_event.at("draws").at(1).get<int>(), 1);
	CHECK_EQ(draw_event.at("draws").at(2).get<int>(), 1);
	for (int player = 0; player < 3; ++player) {
		CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 7);
	}
	CHECK_EQ(view_of(engine, 1).at("players").at(1).value("hand_count", -1), 7);
}

static void test_catalog_and_views() {
	json catalog = Engine::get_catalog();
	CHECK_EQ(catalog.value("ok", false), true);
	CHECK_EQ(catalog.at("types").size(), static_cast<size_t>(kTypeCount));
	struct RoyalRow {
		int index;
		const char *id;
		int value;
		int penalty;
		int count_3p;
		int count_4p;
		int count_as_type;
		int count_as_count;
	};
	const RoyalRow rows[] = {
			{GREEN_APPLE, "green_apple", 4, 3, 2, 2, APPLE, 2},
			{GOLDEN_APPLE, "golden_apple", 6, 4, 1, 2, APPLE, 3},
			{GOUDA_CHEESE, "gouda_cheese", 6, 4, 2, 2, CHEESE, 2},
			{BLEU_CHEESE, "bleu_cheese", 9, 5, 0, 1, CHEESE, 3},
			{RYE_BREAD, "rye_bread", 6, 4, 0, 2, BREAD, 2},
			{PUMPERNICKEL_BREAD, "pumpernickel_bread", 9, 5, 0, 1, BREAD, 3},
			{ROYAL_ROOSTER, "royal_rooster", 8, 4, 1, 2, CHICKEN, 2},
	};
	const char *fields[] = {"id", "legal", "value", "penalty", "count_3p", "count_4p", "king_bonus", "queen_bonus",
			"royal", "count_as_type", "count_as_count"};
	for (int index = 0; index < kTypeCount; ++index) {
		const json &type = catalog.at("types").at(index);
		for (const char *field : fields) {
			CHECK(type.contains(field));
		}
		const std::string expected_id = (index < 8) ? std::string(kCardDefs[index].id) : std::string(rows[index - 8].id);
		CHECK_EQ(type.at("id").get<std::string>(), expected_id);
		CHECK_EQ(type.value("legal", !kCardDefs[index].legal), kCardDefs[index].legal);
		CHECK_EQ(type.value("value", -1), kCardDefs[index].value);
		CHECK_EQ(type.value("penalty", -1), kCardDefs[index].penalty);
		CHECK_EQ(type.value("count_3p", -1), kCardDefs[index].count_3p);
		CHECK_EQ(type.value("count_4p", -1), kCardDefs[index].count_4p);
		CHECK_EQ(type.value("king_bonus", -1), kCardDefs[index].king_bonus);
		CHECK_EQ(type.value("queen_bonus", -1), kCardDefs[index].queen_bonus);
		CHECK_EQ(type.value("royal", !kCardDefs[index].royal), kCardDefs[index].royal);
		CHECK_EQ(type.value("count_as_type", 99), kCardDefs[index].count_as_type);
		CHECK_EQ(type.value("count_as_count", -99), kCardDefs[index].count_as_count);
	}
	for (const RoyalRow &row : rows) {
		const json &type = catalog.at("types").at(row.index);
		CHECK_EQ(type.at("id").get<std::string>(), std::string(row.id));
		CHECK_EQ(type.value("value", -1), row.value);
		CHECK_EQ(type.value("penalty", -1), row.penalty);
		CHECK_EQ(type.value("count_3p", -1), row.count_3p);
		CHECK_EQ(type.value("count_4p", -1), row.count_4p);
		CHECK_EQ(type.value("count_as_type", -2), row.count_as_type);
		CHECK_EQ(type.value("count_as_count", -1), row.count_as_count);
		CHECK_EQ(type.value("royal", false), true);
		CHECK_EQ(type.value("legal", true), false);
	}
	for (int index = 0; index < 8; ++index) {
		const json &type = catalog.at("types").at(index);
		CHECK_EQ(type.value("royal", true), false);
		CHECK_EQ(type.value("count_as_type", 99), -1);
		CHECK_EQ(type.value("count_as_count", -99), 0);
	}

	// Every view exposes options and 15-slot count arrays; legal stays length 4.
	Engine engine;
	expect_ok(start_game_options(engine, 4, true, 7, 10, 7777, 0), "start catalog/view shape game");
	json view = view_of(engine, 0);
	CHECK_EQ(view.at("options").value("use_royal_goods", false), true);
	CHECK_EQ(view.at("options").value("hand_size", 0), 7);
	CHECK_EQ(view.at("options").value("remove_random", -1), 10);
	CHECK_EQ(view.at("players").size(), static_cast<size_t>(4));
	const json &own = view.at("players").at(0);
	CHECK_EQ(own.at("hand").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(own.at("bag").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(own.at("stand").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(own.at("contraband").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(own.at("legal").size(), static_cast<size_t>(4));
	CHECK_EQ(own.at("hand_count").get<int>(), 7);
	for (int player = 0; player < 4; ++player) {
		const json &pj = view.at("players").at(player);
		CHECK_EQ(pj.at("legal").size(), static_cast<size_t>(4));
		if (player != 0) {
			CHECK(pj.at("hand").is_null());
			CHECK(pj.at("bag").is_null());
			CHECK(pj.at("stand").is_null());
			CHECK(pj.at("contraband").is_null());
		}
	}
	CHECK_EQ(view.at("discard_piles").size(), static_cast<size_t>(2));
	CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
	CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
	CHECK_EQ(view.at("market").at("queue").size(), 3);
	CHECK_EQ(view.at("declaration").at("queue").size(), 0);
	CHECK(view.at("inspection").at("offer").is_null());
	CHECK(view.at("pending").is_null());
	CHECK(!view.contains("game_over"));
	for (int viewer = 0; viewer < 4; ++viewer) {
		json viewer_view = view_of(engine, viewer);
		CHECK_EQ(viewer_view.at("options").size(), static_cast<size_t>(4));
		CHECK_EQ(viewer_view.at("options").value("hand_size", 0), 7);
		CHECK_EQ(viewer_view.at("options").value("use_royal_goods", false), true);
		CHECK_EQ(viewer_view.at("options").value("remove_random", -1), 10);
		CHECK_EQ(viewer_view.at("options").value("quick_game", true), false);
	}
}

static void test_royal_inspection() {
	const int royal_ids[7] = {GREEN_APPLE, GOLDEN_APPLE, GOUDA_CHEESE, BLEU_CHEESE, RYE_BREAD, PUMPERNICKEL_BREAD, ROYAL_ROOSTER};
	for (int royal : royal_ids) {
		Engine engine;
		expect_ok(start_game_options(engine, 3, true, 6, 0, 800, 0), "start royal confiscation");
		reset_for_inspection(engine, 3, 0, 1);
		PlayerState &merchant = EngineTestAccess::player(engine, 1);
		PlayerState &sheriff = EngineTestAccess::player(engine, 0);
		merchant.bag.fill(0);
		merchant.bag[royal] = 1;
		merchant.bag_locked = true;
		merchant.declared = true;
		merchant.declared_type = APPLE;
		merchant.declared_count = 1;
		merchant.resolved = false;
		merchant.gold = 50;
		merchant.stand.fill(0);
		sheriff.gold = 50;
		sheriff.stand.fill(0);
		const size_t before = EngineTestAccess::discards(engine)[0].size();
		expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "royal confiscation select");
		expect_ok(engine.apply_action(0, json{{"type", "inspect"}, {"discard_pile", 0}}), "royal confiscation inspect");
		CHECK_EQ(merchant.gold, 50 - kCardDefs[royal].penalty);
		CHECK_EQ(sheriff.gold, 50 + kCardDefs[royal].penalty);
		CHECK_EQ(merchant.stand[royal], 0);
		CHECK_EQ(merchant.stand[APPLE], 0);
		CHECK_EQ(EngineTestAccess::discards(engine)[0].size(), before + 1);
		json event = last_event(engine, "bag_inspected");
		CHECK(event.is_object());
		CHECK_EQ(event.value("truthful", true), false);
		CHECK_EQ(event.value("fine", -1), kCardDefs[royal].penalty);
		CHECK_EQ(event.at("confiscated").at(royal).get<int>(), 1);
		CHECK_EQ(event.at("confiscated").size(), static_cast<size_t>(kTypeCount));
		CHECK_EQ(event.at("contents").size(), static_cast<size_t>(kTypeCount));
		CHECK_EQ(event.at("kept").size(), static_cast<size_t>(kTypeCount));
	}

	// Declared legal goods stay with the merchant; the hidden Royal Good is confiscated.
	Engine mixed;
	expect_ok(start_game_options(mixed, 3, true, 6, 0, 801, 0), "start mixed royal inspection");
	reset_for_inspection(mixed, 3, 0, 1);
	PlayerState &mixed_merchant = EngineTestAccess::player(mixed, 1);
	PlayerState &mixed_sheriff = EngineTestAccess::player(mixed, 0);
	mixed_merchant.bag.fill(0);
	mixed_merchant.bag[APPLE] = 1;
	mixed_merchant.bag[GOUDA_CHEESE] = 1;
	mixed_merchant.bag_locked = true;
	mixed_merchant.declared = true;
	mixed_merchant.declared_type = APPLE;
	mixed_merchant.declared_count = 2;
	mixed_merchant.resolved = false;
	mixed_merchant.gold = 50;
	mixed_merchant.stand.fill(0);
	mixed_sheriff.gold = 50;
	mixed_sheriff.stand.fill(0);
	const size_t mixed_before = EngineTestAccess::discards(mixed)[1].size();
	expect_ok(mixed.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "mixed royal select");
	expect_ok(mixed.apply_action(0, json{{"type", "inspect"}, {"discard_pile", 1}}), "mixed royal inspect");
	CHECK_EQ(mixed_merchant.stand[APPLE], 1);
	CHECK_EQ(mixed_merchant.stand[GOUDA_CHEESE], 0);
	CHECK_EQ(mixed_merchant.gold, 46);
	CHECK_EQ(mixed_sheriff.gold, 54);
	CHECK_EQ(EngineTestAccess::discards(mixed)[1].size(), mixed_before + 1);
	CHECK_EQ(EngineTestAccess::discards(mixed)[0].size(), 5);
	json mixed_event = last_event(mixed, "bag_inspected");
	CHECK_EQ(mixed_event.value("fine", -1), 4);
	CHECK_EQ(mixed_event.at("kept").at(APPLE).get<int>(), 1);
	CHECK_EQ(mixed_event.at("confiscated").at(GOUDA_CHEESE).get<int>(), 1);

	// Passing a bag with Royal Goods: self view exposes a 15-slot contraband
	// array with legal slots zeroed, and scoring counts the royal face value.
	Engine pass_engine;
	expect_ok(start_game_options(pass_engine, 3, true, 6, 0, 802, 0), "start royal pass");
	reset_for_inspection(pass_engine, 3, 0, 1);
	PlayerState &pass_merchant = EngineTestAccess::player(pass_engine, 1);
	PlayerState &pass_sheriff = EngineTestAccess::player(pass_engine, 0);
	pass_merchant.bag.fill(0);
	pass_merchant.bag[APPLE] = 1;
	pass_merchant.bag[GOUDA_CHEESE] = 1;
	pass_merchant.bag[GOLDEN_APPLE] = 1;
	pass_merchant.bag_locked = true;
	pass_merchant.declared = true;
	pass_merchant.declared_type = APPLE;
	pass_merchant.declared_count = 3;
	pass_merchant.resolved = false;
	pass_merchant.gold = 50;
	pass_merchant.stand.fill(0);
	pass_sheriff.gold = 50;
	pass_sheriff.stand.fill(0);
	expect_ok(pass_engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "royal pass select");
	expect_ok(pass_engine.apply_action(0, json{{"type", "pass"}}), "royal pass");
	CHECK_EQ(pass_merchant.stand[APPLE], 1);
	CHECK_EQ(pass_merchant.stand[GOUDA_CHEESE], 1);
	CHECK_EQ(pass_merchant.stand[GOLDEN_APPLE], 1);
	CHECK_EQ(pass_merchant.passed, true);
	CHECK_EQ(pass_merchant.gold, 50);
	json self_view = view_of(pass_engine, 1);
	const json &me = self_view.at("players").at(1);
	CHECK_EQ(me.at("stand").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(me.at("contraband").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(me.at("legal").size(), static_cast<size_t>(4));
	CHECK_EQ(me.at("contraband").at(APPLE).get<int>(), 0);
	CHECK_EQ(me.at("contraband").at(CHEESE).get<int>(), 0);
	CHECK_EQ(me.at("contraband").at(GOUDA_CHEESE).get<int>(), 1);
	CHECK_EQ(me.at("contraband").at(GOLDEN_APPLE).get<int>(), 1);
	CHECK_EQ(me.at("legal").at(APPLE).get<int>(), 1);
	CHECK_EQ(me.at("legal").at(CHEESE).get<int>(), 0);
	CHECK_EQ(me.at("legal_count").get<int>(), 1);
	CHECK_EQ(me.at("contraband_count").get<int>(), 2);
	CHECK_EQ(me.at("stand_revealed").get<bool>(), true);
	json public_view = view_of(pass_engine, 2);
	const json &pub = public_view.at("players").at(1);
	CHECK(pub.at("stand").is_null());
	CHECK(pub.at("contraband").is_null());
	CHECK_EQ(pub.at("contraband_count").get<int>(), 2);
	CHECK_EQ(pub.at("legal_count").get<int>(), 1);
	CHECK_EQ(pub.at("legal").at(APPLE).get<int>(), 1);
	json passed_event = last_event(pass_engine, "bag_passed");
	CHECK(passed_event.is_object());
	CHECK_EQ(passed_event.value("revealed_contraband_count", -1), 2);
	CHECK_EQ(passed_event.at("revealed_legal").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(passed_event.at("revealed_legal").at(APPLE).get<int>(), 1);
	CHECK_EQ(passed_event.at("revealed_legal").at(GOLDEN_APPLE).get<int>(), 0);
	json scores = EngineTestAccess::scores(pass_engine);
	CHECK_EQ(score_for(scores, 1, "goods_value"), 14);
	CHECK_EQ(score_for(scores, 1, "legal_value"), 2);
	CHECK_EQ(score_for(scores, 1, "contraband_value"), 12);
	CHECK_EQ(score_for(scores, 1, "legal_count"), 1);
	CHECK_EQ(score_for(scores, 1, "contraband_count"), 2);
	CHECK_EQ(score_for(scores, 1, "bonus"), 35);
	CHECK_EQ(score_for(scores, 1, "total"), 99);

	// Royal Goods cannot be declared as legal goods.
	Engine declare_engine;
	expect_ok(start_game_options(declare_engine, 3, true, 6, 0, 803, 0), "start royal declare test");
	expect_ok(declare_engine.apply_action(1, json{{"type", "market"}, {"set_aside", zero_counts()}, {"discard_pile", 0}}),
			"royal declare market 1");
	expect_ok(declare_engine.apply_action(2, json{{"type", "market"}, {"set_aside", zero_counts()}, {"discard_pile", 0}}),
			"royal declare market 2");
	CHECK_EQ(view_of(declare_engine, 0).value("phase", ""), std::string("load"));
	PlayerState &d1 = EngineTestAccess::player(declare_engine, 1);
	PlayerState &d2 = EngineTestAccess::player(declare_engine, 2);
	const int d1_type = first_owned_type(d1);
	const int d2_type = first_owned_type(d2);
	CHECK(d1_type >= 0 && d2_type >= 0);
	expect_ok(declare_engine.apply_action(1, json{{"type", "load_bag"}, {"cards", counts_json({{d1_type, 1}})}}),
			"royal declare load 1");
	expect_ok(declare_engine.apply_action(2, json{{"type", "load_bag"}, {"cards", counts_json({{d2_type, 1}})}}),
			"royal declare load 2");
	CHECK_EQ(view_of(declare_engine, 0).value("phase", ""), std::string("declaration"));
	expect_fail(declare_engine.apply_action(1, json{{"type", "declare"}, {"goods", GOUDA_CHEESE}, {"count", 1}}),
			"declare gouda cheese");
	expect_fail(declare_engine.apply_action(1, json{{"type", "declare"}, {"goods", GREEN_APPLE}, {"count", 1}}),
			"declare green apple");
	CHECK_EQ(view_of(declare_engine, 0).value("phase", ""), std::string("declaration"));
	expect_ok(declare_engine.apply_action(1, json{{"type", "declare"}, {"goods", APPLE}, {"count", 1}}),
			"declare legal good after royal rejection");
}

static void test_royal_bribe() {
	Engine engine;
	expect_ok(start_game_options(engine, 3, true, 6, 0, 810, 0), "start royal bribe");
	reset_for_inspection(engine, 3, 0, 1);
	PlayerState &merchant = EngineTestAccess::player(engine, 1);
	PlayerState &sheriff = EngineTestAccess::player(engine, 0);
	merchant.gold = 20;
	merchant.stand.fill(0);
	merchant.stand[APPLE] = 1;
	merchant.stand[GOUDA_CHEESE] = 1;
	merchant.bag.fill(0);
	merchant.bag[APPLE] = 1;
	merchant.bag[GREEN_APPLE] = 1;
	merchant.bag[BLEU_CHEESE] = 1;
	merchant.bag_locked = true;
	merchant.declared = true;
	merchant.declared_type = APPLE;
	merchant.declared_count = 3;
	merchant.resolved = false;
	sheriff.gold = 30;
	sheriff.stand.fill(0);

	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "royal bribe select");
	expect_fail(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 0}, {"stand_goods", counts_json({{GOUDA_CHEESE, 2}})}, {"bag_goods", zero_counts()}}),
			"offer more royal stand goods than held");
	expect_fail(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 0}, {"stand_goods", zero_counts()}, {"bag_goods", counts_json({{GOLDEN_APPLE, 4}})}}),
			"offer too many royal bag cards");
	expect_ok(engine.apply_action(1, json{
			{"type", "offer"},
			{"gold", 3},
			{"stand_goods", counts_json({{GOUDA_CHEESE, 1}})},
			{"bag_goods", counts_json({{GREEN_APPLE, 1}, {BLEU_CHEESE, 1}})},
	}), "valid royal offer");
	json offer_view = view_of(engine, 0);
	CHECK(offer_view.at("inspection").at("offer").is_object());
	CHECK_EQ(offer_view.at("inspection").at("offer").at("stand_goods").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(offer_view.at("inspection").at("offer").at("bag_goods").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(offer_view.at("inspection").at("offer").at("stand_goods").at(GOUDA_CHEESE).get<int>(), 1);

	expect_ok(engine.apply_action(0, json{{"type", "accept_offer"}}), "accept royal offer");
	CHECK_EQ(merchant.gold, 17);
	CHECK_EQ(sheriff.gold, 33);
	CHECK_EQ(merchant.stand[GOUDA_CHEESE], 0);
	CHECK_EQ(sheriff.stand[GOUDA_CHEESE], 1);
	CHECK_EQ(sheriff.stand[GREEN_APPLE], 1);
	CHECK_EQ(sheriff.stand[BLEU_CHEESE], 1);
	CHECK_EQ(merchant.stand[GREEN_APPLE], 0);
	CHECK_EQ(merchant.stand[BLEU_CHEESE], 0);
	CHECK_EQ(merchant.stand[APPLE], 2);
	CHECK_EQ(merchant.stand[CHEESE], 0);
	CHECK_EQ(merchant.passed, true);
	json passed = last_event(engine, "bag_passed");
	CHECK(passed.is_object());
	CHECK_EQ(passed.value("bribed", false), true);
	CHECK_EQ(passed.at("bribe").at("stand_goods").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(passed.at("bribe").at("bag_goods_promised").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").at(GREEN_APPLE).get<int>(), 1);
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").at(BLEU_CHEESE).get<int>(), 1);
	CHECK_EQ(passed.at("bribe").at("bag_goods_promised").at(GREEN_APPLE).get<int>(), 1);
	CHECK_EQ(passed.at("bribe").at("bag_goods_paid").at(GOLDEN_APPLE).get<int>(), 0);
	CHECK_EQ(passed.at("bribe").at("stand_goods").at(GOUDA_CHEESE).get<int>(), 1);
	CHECK_EQ(passed.at("revealed_legal").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(passed.at("revealed_legal").at(APPLE).get<int>(), 1);
	CHECK_EQ(passed.value("revealed_contraband_count", -1), 0);

	// A Royal Good can be offered from the stand; an imaginary Royal promise is not paid.
	reset_for_inspection(engine, 3, 0, 1);
	PlayerState &merchant2 = EngineTestAccess::player(engine, 1);
	PlayerState &sheriff2 = EngineTestAccess::player(engine, 0);
	merchant2.gold = 20;
	merchant2.stand.fill(0);
	merchant2.stand[ROYAL_ROOSTER] = 1;
	merchant2.bag.fill(0);
	merchant2.bag[APPLE] = 1;
	merchant2.bag[GREEN_APPLE] = 1;
	merchant2.bag_locked = true;
	merchant2.declared = true;
	merchant2.declared_type = APPLE;
	merchant2.declared_count = 2;
	merchant2.resolved = false;
	sheriff2.gold = 30;
	sheriff2.stand.fill(0);
	expect_ok(engine.apply_action(0, json{{"type", "select_target"}, {"target", 1}}), "royal stand bribe select");
	expect_ok(engine.apply_action(1, json{
			{"type", "offer"}, {"gold", 0},
			{"stand_goods", counts_json({{ROYAL_ROOSTER, 1}})},
			{"bag_goods", counts_json({{GOLDEN_APPLE, 1}})}}),
			"royal stand offer with imaginary bag promise");
	expect_ok(engine.apply_action(0, json{{"type", "accept_offer"}}), "accept royal stand offer");
	CHECK_EQ(sheriff2.stand[ROYAL_ROOSTER], 1);
	CHECK_EQ(sheriff2.stand[GOLDEN_APPLE], 0);
	CHECK_EQ(merchant2.stand[ROYAL_ROOSTER], 0);
	CHECK_EQ(merchant2.stand[APPLE], 1);
	CHECK_EQ(merchant2.stand[GREEN_APPLE], 1);
	CHECK_EQ(merchant2.gold, 20);
	json fake_passed = last_event(engine, "bag_passed");
	CHECK_EQ(fake_passed.at("bribe").at("bag_goods_promised").at(GOLDEN_APPLE).get<int>(), 1);
	CHECK_EQ(fake_passed.at("bribe").at("bag_goods_paid").at(GOLDEN_APPLE).get<int>(), 0);
	CHECK_EQ(fake_passed.value("revealed_contraband_count", -1), 1);
	CHECK_EQ(fake_passed.at("revealed_legal").at(APPLE).get<int>(), 1);
}

static void test_royal_debt() {
	Engine engine;
	expect_ok(start_game_options(engine, 3, true, 6, 0, 900, 0), "start royal debt");
	EngineTestAccess::set_phase(engine, Phase::RoundEnd);
	EngineTestAccess::set_sheriff(engine, 0);
	reset_stands_and_gold(engine, 3);
	PlayerState &debtor = EngineTestAccess::player(engine, 1);
	PlayerState &creditor = EngineTestAccess::player(engine, 0);
	debtor.stand[APPLE] = 1;
	debtor.stand[GOUDA_CHEESE] = 1;
	debtor.stand[GREEN_APPLE] = 1;
	PendingPayment &pending = EngineTestAccess::pending(engine);
	pending = PendingPayment{};
	pending.active = true;
	pending.debtor = 1;
	pending.creditor = 0;
	pending.remaining = 10;
	pending.purpose = PaymentPurpose::InspectionFine;

	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{GOUDA_CHEESE, 1}, {GREEN_APPLE, 1}})}}),
			"royal debt without legal goods");
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {GOUDA_CHEESE, 1}})}}),
			"royal debt partial contraband");
	expect_ok(engine.apply_action(1, json{{"type", "pay_debt"},
										  {"goods", counts_json({{APPLE, 1}, {GOUDA_CHEESE, 1}, {GREEN_APPLE, 1}})}}),
			"royal debt full payment");
	CHECK(!pending.active);
	CHECK_EQ(debtor.stand[APPLE], 0);
	CHECK_EQ(debtor.stand[GOUDA_CHEESE], 0);
	CHECK_EQ(debtor.stand[GREEN_APPLE], 0);
	CHECK_EQ(creditor.stand[APPLE], 1);
	CHECK_EQ(creditor.stand[GOUDA_CHEESE], 1);
	CHECK_EQ(creditor.stand[GREEN_APPLE], 1);
	json debt_event = last_event(engine, "debt_paid");
	CHECK(debt_event.is_object());
	CHECK_EQ(debt_event.at("goods").size(), static_cast<size_t>(kTypeCount));
	CHECK_EQ(debt_event.at("goods").at(GOUDA_CHEESE).get<int>(), 1);
	CHECK_EQ(debt_event.at("goods").at(GREEN_APPLE).get<int>(), 1);

	// When the stand's legal goods cover the debt, Royal Goods cannot be added.
	debtor.stand.fill(0);
	debtor.stand[APPLE] = 2;
	debtor.stand[GOUDA_CHEESE] = 1;
	creditor.stand.fill(0);
	pending = PendingPayment{};
	pending.active = true;
	pending.debtor = 1;
	pending.creditor = 0;
	pending.remaining = 4;
	pending.purpose = PaymentPurpose::InspectionFine;
	expect_fail(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 1}, {GOUDA_CHEESE, 1}})}}),
			"royal contraband while legal goods cover debt");
	expect_ok(engine.apply_action(1, json{{"type", "pay_debt"}, {"goods", counts_json({{APPLE, 2}})}}),
			"legal-only debt payment with royal on stand");
	CHECK(!pending.active);
	CHECK_EQ(creditor.stand[APPLE], 2);
	CHECK_EQ(creditor.stand[GOUDA_CHEESE], 0);
	CHECK_EQ(debtor.stand[GOUDA_CHEESE], 1);
}

static void test_royal_scoring() {
	// 10 cheese + Gouda (counts as 2 cheese) = 12 cheese beats 11 real cheese.
	Engine engine;
	expect_ok(start_game_options(engine, 3, true, 6, 0, 950, 0), "start royal scoring");
	reset_stands_and_gold(engine, 3);
	PlayerState &p0 = EngineTestAccess::player(engine, 0);
	PlayerState &p1 = EngineTestAccess::player(engine, 1);
	p0.stand[CHEESE] = 10;
	p0.stand[GOUDA_CHEESE] = 1;
	p1.stand[CHEESE] = 11;
	json scores = EngineTestAccess::scores(engine);
	CHECK_EQ(score_for(scores, 0, "goods_value"), 36);
	CHECK_EQ(score_for(scores, 0, "legal_value"), 30);
	CHECK_EQ(score_for(scores, 0, "contraband_value"), 6);
	CHECK_EQ(score_for(scores, 0, "legal_count"), 10);
	CHECK_EQ(score_for(scores, 0, "contraband_count"), 1);
	CHECK_EQ(score_for(scores, 0, "bonus"), 15);
	CHECK_EQ(score_for(scores, 0, "total"), 51);
	CHECK_EQ(score_for(scores, 1, "goods_value"), 33);
	CHECK_EQ(score_for(scores, 1, "legal_value"), 33);
	CHECK_EQ(score_for(scores, 1, "contraband_value"), 0);
	CHECK_EQ(score_for(scores, 1, "legal_count"), 11);
	CHECK_EQ(score_for(scores, 1, "contraband_count"), 0);
	CHECK_EQ(score_for(scores, 1, "bonus"), 10);
	CHECK_EQ(score_for(scores, 1, "total"), 43);
	CHECK_EQ(score_for(scores, 0, "rank"), 1);
	CHECK_EQ(score_for(scores, 1, "rank"), 2);
	CHECK(is_winner(scores, 0));
	CHECK(!is_winner(scores, 1));

	// Golden apple (3 apples) ties three real apples for King; the tied
	// King+Queen bonus is split, and the Royal Good is not a legal_count card.
	Engine tie;
	expect_ok(start_game_options(tie, 3, true, 6, 0, 951, 0), "start royal conversion tie");
	reset_stands_and_gold(tie, 3);
	EngineTestAccess::player(tie, 0).stand[GOLDEN_APPLE] = 1;
	EngineTestAccess::player(tie, 1).stand[APPLE] = 3;
	json tie_scores = EngineTestAccess::scores(tie);
	CHECK_EQ(score_for(tie_scores, 0, "bonus"), 15);
	CHECK_EQ(score_for(tie_scores, 0, "total"), 21);
	CHECK_EQ(score_for(tie_scores, 0, "legal_count"), 0);
	CHECK_EQ(score_for(tie_scores, 0, "contraband_count"), 1);
	CHECK_EQ(score_for(tie_scores, 1, "bonus"), 15);
	CHECK_EQ(score_for(tie_scores, 1, "total"), 21);
	CHECK_EQ(score_for(tie_scores, 1, "legal_count"), 3);
	CHECK_EQ(score_for(tie_scores, 1, "contraband_count"), 0);
	CHECK_EQ(score_for(tie_scores, 0, "rank"), 2);
	CHECK_EQ(score_for(tie_scores, 1, "rank"), 1);
	CHECK(!is_winner(tie_scores, 0));
	CHECK(is_winner(tie_scores, 1));

	// Equal totals and legal counts: Royal Goods count as contraband for the tie-break.
	Engine tiebreak;
	expect_ok(start_game_options(tiebreak, 3, true, 6, 0, 952, 0), "start royal contraband tiebreak");
	reset_stands_and_gold(tiebreak, 3);
	PlayerState &t0 = EngineTestAccess::player(tiebreak, 0);
	PlayerState &t1 = EngineTestAccess::player(tiebreak, 1);
	PlayerState &t2 = EngineTestAccess::player(tiebreak, 2);
	t0.stand[GREEN_APPLE] = 1;
	t1.gold = 14;
	t2.stand[APPLE] = 5;
	json tiebreak_scores = EngineTestAccess::scores(tiebreak);
	CHECK_EQ(score_for(tiebreak_scores, 2, "bonus"), 20);
	CHECK_EQ(score_for(tiebreak_scores, 2, "total"), 30);
	CHECK_EQ(score_for(tiebreak_scores, 2, "rank"), 1);
	CHECK_EQ(score_for(tiebreak_scores, 0, "bonus"), 10);
	CHECK_EQ(score_for(tiebreak_scores, 0, "total"), 14);
	CHECK_EQ(score_for(tiebreak_scores, 0, "legal_count"), 0);
	CHECK_EQ(score_for(tiebreak_scores, 0, "contraband_count"), 1);
	CHECK_EQ(score_for(tiebreak_scores, 1, "total"), 14);
	CHECK_EQ(score_for(tiebreak_scores, 1, "legal_count"), 0);
	CHECK_EQ(score_for(tiebreak_scores, 1, "contraband_count"), 0);
	CHECK_EQ(score_for(tiebreak_scores, 0, "rank"), 2);
	CHECK_EQ(score_for(tiebreak_scores, 1, "rank"), 3);
	CHECK(is_winner(tiebreak_scores, 2));
	CHECK(!is_winner(tiebreak_scores, 0));

	// Bread conversion: rye bread = 2 bread, pumpernickel = 3 bread.
	Engine bread;
	expect_ok(start_game_options(bread, 3, true, 6, 0, 953, 0), "start royal bread conversion");
	reset_stands_and_gold(bread, 3);
	EngineTestAccess::player(bread, 0).stand[RYE_BREAD] = 1;
	EngineTestAccess::player(bread, 1).stand[BREAD] = 1;
	EngineTestAccess::player(bread, 2).stand[PUMPERNICKEL_BREAD] = 1;
	json bread_scores = EngineTestAccess::scores(bread);
	CHECK_EQ(score_for(bread_scores, 2, "bonus"), 15);
	CHECK_EQ(score_for(bread_scores, 0, "bonus"), 10);
	CHECK_EQ(score_for(bread_scores, 1, "bonus"), 0);
	CHECK_EQ(score_for(bread_scores, 2, "total"), 24);
	CHECK_EQ(score_for(bread_scores, 0, "total"), 16);
	CHECK_EQ(score_for(bread_scores, 1, "total"), 3);
	CHECK_EQ(score_for(bread_scores, 2, "legal_count"), 0);
	CHECK_EQ(score_for(bread_scores, 2, "contraband_count"), 1);

	// Chicken conversion: Royal Rooster = 2 chicken.
	Engine chicken;
	expect_ok(start_game_options(chicken, 3, true, 6, 0, 954, 0), "start royal chicken conversion");
	reset_stands_and_gold(chicken, 3);
	EngineTestAccess::player(chicken, 0).stand[ROYAL_ROOSTER] = 1;
	EngineTestAccess::player(chicken, 1).stand[CHICKEN] = 1;
	json chicken_scores = EngineTestAccess::scores(chicken);
	CHECK_EQ(score_for(chicken_scores, 0, "bonus"), 10);
	CHECK_EQ(score_for(chicken_scores, 1, "bonus"), 5);
	CHECK_EQ(score_for(chicken_scores, 0, "total"), 18);
	CHECK_EQ(score_for(chicken_scores, 1, "total"), 9);
}

static void test_scoring() {
	Engine engine;
	expect_ok(start_game(engine, 4, 333, 0), "start scoring test");
	reset_stands_and_gold(engine, 4);
	PlayerState &p0 = EngineTestAccess::player(engine, 0);
	PlayerState &p1 = EngineTestAccess::player(engine, 1);
	PlayerState &p2 = EngineTestAccess::player(engine, 2);
	PlayerState &p3 = EngineTestAccess::player(engine, 3);
	p0.stand[APPLE] = 3;
	p0.stand[CHICKEN] = 1;
	p0.stand[PEPPER] = 1;
	p0.gold = 10;
	p1.stand[APPLE] = 2;
	p1.stand[CHEESE] = 2;
	p1.stand[BREAD] = 1;
	p1.gold = 20;
	p2.stand[APPLE] = 1;
	p2.stand[CHEESE] = 1;
	p2.stand[CHICKEN] = 2;
	p2.gold = 30;
	p3.stand[CHICKEN] = 1;
	p3.gold = 40;
	json scores = EngineTestAccess::scores(engine);
	CHECK_EQ(score_for(scores, 0, "total"), 48);
	CHECK_EQ(score_for(scores, 1, "total"), 73);
	CHECK_EQ(score_for(scores, 2, "total"), 63);
	CHECK_EQ(score_for(scores, 3, "total"), 46);
	CHECK_EQ(score_for(scores, 0, "bonus"), 22);
	CHECK_EQ(score_for(scores, 1, "bonus"), 40);
	CHECK_EQ(score_for(scores, 2, "bonus"), 20);
	CHECK_EQ(score_for(scores, 3, "bonus"), 2);
	CHECK_EQ(score_for(scores, 0, "rank"), 3);
	CHECK_EQ(score_for(scores, 1, "rank"), 1);
	CHECK_EQ(score_for(scores, 2, "rank"), 2);
	CHECK_EQ(score_for(scores, 3, "rank"), 4);
	CHECK(is_winner(scores, 1));
	CHECK(!is_winner(scores, 2));

	// Three-way tie for King grants each player (King + Queen) / 3, no Queen.
	Engine tied;
	expect_ok(start_game(tied, 3, 334, 0), "start tied scoring test");
	reset_stands_and_gold(tied, 3);
	for (int player = 0; player < 3; ++player) {
		EngineTestAccess::player(tied, player).stand[APPLE] = 2;
	}
	json tied_scores = EngineTestAccess::scores(tied);
	for (int player = 0; player < 3; ++player) {
		CHECK_EQ(score_for(tied_scores, player, "total"), 14);
		CHECK(is_winner(tied_scores, player));
	}

	// Tie for King: no second place bonus.
	Engine king_tie;
	expect_ok(start_game(king_tie, 3, 335, 0), "start king tie test");
	reset_stands_and_gold(king_tie, 3);
	EngineTestAccess::player(king_tie, 0).stand[APPLE] = 4;
	EngineTestAccess::player(king_tie, 1).stand[APPLE] = 4;
	EngineTestAccess::player(king_tie, 2).stand[APPLE] = 1;
	json king_scores = EngineTestAccess::scores(king_tie);
	CHECK_EQ(score_for(king_scores, 0, "total"), 23);
	CHECK_EQ(score_for(king_scores, 1, "total"), 23);
	CHECK_EQ(score_for(king_scores, 2, "total"), 2);
	CHECK(is_winner(king_scores, 0));
	CHECK(is_winner(king_scores, 1));
	CHECK(!is_winner(king_scores, 2));

	// Tie for Queen splits the Queen bonus.
	Engine queen_tie;
	expect_ok(start_game(queen_tie, 4, 336, 0), "start queen tie test");
	reset_stands_and_gold(queen_tie, 4);
	EngineTestAccess::player(queen_tie, 0).stand[APPLE] = 4;
	EngineTestAccess::player(queen_tie, 1).stand[APPLE] = 2;
	EngineTestAccess::player(queen_tie, 2).stand[APPLE] = 2;
	json queen_scores = EngineTestAccess::scores(queen_tie);
	CHECK_EQ(score_for(queen_scores, 0, "total"), 28);
	CHECK_EQ(score_for(queen_scores, 1, "total"), 9);
	CHECK_EQ(score_for(queen_scores, 2, "total"), 9);
	CHECK_EQ(score_for(queen_scores, 3, "total"), 0);

	// Final tie break: more contraband cards wins after equal points and legal counts.
	Engine tiebreak;
	expect_ok(start_game(tiebreak, 3, 337, 0), "start tiebreak test");
	reset_stands_and_gold(tiebreak, 3);
	EngineTestAccess::player(tiebreak, 0).gold = 10;
	EngineTestAccess::player(tiebreak, 1).gold = 2;
	EngineTestAccess::player(tiebreak, 1).stand[SILK] = 1;
	json tiebreak_scores = EngineTestAccess::scores(tiebreak);
	CHECK_EQ(score_for(tiebreak_scores, 0, "total"), 10);
	CHECK_EQ(score_for(tiebreak_scores, 1, "total"), 10);
	CHECK_EQ(score_for(tiebreak_scores, 1, "rank"), 1);
	CHECK_EQ(score_for(tiebreak_scores, 0, "rank"), 2);
	CHECK(is_winner(tiebreak_scores, 1));
}

static void test_quick_game_config() {
	const json people = players_json(3);

	// quick_game=true: one round per player (3/4/5); everything else is unchanged.
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game_options(engine, count, false, 6, 0, 880 + count, 0, true),
				"start quick " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		CHECK_EQ(view.at("options").size(), static_cast<size_t>(4));
		CHECK_EQ(view.at("options").value("quick_game", false), true);
		CHECK_EQ(view.at("options").value("use_royal_goods", true), false);
		CHECK_EQ(view.at("options").value("hand_size", 0), 6);
		CHECK_EQ(view.at("options").value("remove_random", -1), 0);
		CHECK_EQ(view.value("total_rounds", 0), count);
		CHECK_EQ(view.value("round", 0), 1);
		CHECK_EQ(view.value("deck_count", -1), (count == 3 ? 156 : 204) - count * 6 - 10);
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(EngineTestAccess::player(engine, player).gold, 50);
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 6);
		}
		json start_event = last_event(engine, "game_start");
		CHECK(start_event.is_object());
		CHECK_EQ(start_event.at("options").size(), static_cast<size_t>(4));
		CHECK_EQ(start_event.at("options").value("quick_game", false), true);
		CHECK_EQ(start_event.value("total_rounds", 0), count);
	}

	// Boolean and 0/1 integer aliases; a false value keeps the long game.
	Engine alias_true;
	expect_ok(alias_true.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"quick_game", true}}),
			"quick_game bool true");
	CHECK_EQ(view_of(alias_true, 0).value("total_rounds", 0), 3);
	CHECK_EQ(view_of(alias_true, 0).at("options").value("quick_game", false), true);
	CHECK_EQ(last_event(alias_true, "game_start").at("options").value("quick_game", false), true);

	Engine alias_false;
	expect_ok(alias_false.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"quick_game", false}}),
			"quick_game bool false");
	CHECK_EQ(view_of(alias_false, 0).value("total_rounds", 0), 9);
	CHECK_EQ(view_of(alias_false, 0).at("options").value("quick_game", true), false);

	Engine alias_one;
	expect_ok(alias_one.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"quick_game", 1}}),
			"quick_game int 1");
	CHECK_EQ(view_of(alias_one, 0).value("total_rounds", 0), 3);
	CHECK_EQ(view_of(alias_one, 0).at("options").value("quick_game", false), true);

	Engine alias_zero;
	expect_ok(alias_zero.start_game(json{{"players", people}, {"seed", 1}, {"starting_sheriff", 0}, {"quick_game", 0}}),
			"quick_game int 0");
	CHECK_EQ(view_of(alias_zero, 0).value("total_rounds", 0), 9);
	CHECK_EQ(view_of(alias_zero, 0).at("options").value("quick_game", true), false);

	// A non-zero starting Sheriff is still respected in a quick game.
	Engine offset;
	expect_ok(start_game_options(offset, 3, false, 6, 0, 885, 2, true), "quick game offset sheriff");
	json offset_view = view_of(offset, 0);
	CHECK_EQ(offset_view.value("sheriff", -1), 2);
	CHECK_EQ(offset_view.value("total_rounds", 0), 3);

	// Quick game combines with Royal Goods, 7-card hands and random removal:
	// only total_rounds changes; deck composition, deal and options stay correct.
	for (int count = 3; count <= 5; ++count) {
		Engine engine;
		expect_ok(start_game_options(engine, count, true, 7, 10, 890 + count, 0, true),
				"start quick royal combo " + std::to_string(count) + "p");
		json view = view_of(engine, 0);
		const int built = (count == 3) ? 162 : 216;
		CHECK_EQ(view.value("total_rounds", 0), count);
		CHECK_EQ(view.value("round", 0), 1);
		CHECK_EQ(view.value("deck_count", -1), built - 10 - count * 7 - 10);
		CHECK_EQ(view.at("options").value("quick_game", false), true);
		CHECK_EQ(view.at("options").value("use_royal_goods", false), true);
		CHECK_EQ(view.at("options").value("hand_size", 0), 7);
		CHECK_EQ(view.at("options").value("remove_random", -1), 10);
		for (int player = 0; player < count; ++player) {
			CHECK_EQ(hand_total(EngineTestAccess::player(engine, player)), 7);
		}
		CHECK_EQ(view.at("discard_piles").at(0).size(), 5);
		CHECK_EQ(view.at("discard_piles").at(1).size(), 5);
		CHECK_EQ(last_event(engine, "random_remove").value("count", -1), 10);
	}

	// Restarting on the same engine resets quick_game to the default (long game).
	Engine restart;
	expect_ok(start_game_options(restart, 4, false, 6, 0, 900, 0, true), "restart quick");
	CHECK_EQ(view_of(restart, 0).value("total_rounds", 0), 4);
	expect_ok(start_game(restart, 4, 901, 0), "restart default");
	json restarted = view_of(restart, 0);
	CHECK_EQ(restarted.value("total_rounds", 0), 8);
	CHECK_EQ(restarted.at("options").value("quick_game", true), false);
	expect_ok(start_game_options(restart, 5, false, 6, 0, 902, 0, true), "restart quick again");
	CHECK_EQ(view_of(restart, 0).value("total_rounds", 0), 5);
	CHECK_EQ(view_of(restart, 0).at("options").value("quick_game", false), true);
}

static void test_full_game_autoplay(int player_count, bool use_royal_goods = false, int hand_size = 6, int remove_random = 0,
		int seed = 0, bool quick_game = false) {
	Engine engine;
	const int actual_seed = seed != 0 ? seed : 2024 + player_count + (quick_game ? 500 : 0);
	const int expected_rounds = quick_game ? player_count : ((player_count == 3) ? (player_count * 3) : (player_count * 2));
	expect_ok(start_game_options(engine, player_count, use_royal_goods, hand_size, remove_random, actual_seed, 0, quick_game),
			"start autoplay " + std::to_string(player_count) + "p");
	json initial = view_of(engine, 0);
	CHECK_EQ(initial.at("options").value("hand_size", 0), hand_size);
	CHECK_EQ(initial.at("options").value("quick_game", !quick_game), quick_game);
	CHECK_EQ(initial.value("total_rounds", 0), expected_rounds);
	CHECK_EQ(initial.value("round", 0), 1);
	CHECK_EQ(initial.value("sheriff", -1), 0);
	int guard = 0;
	while (guard++ < 5000) {
		json view = view_of(engine, 0);
		const std::string phase = view.value("phase", "");
		if (phase == "game_over") {
			CHECK(view.contains("game_over"));
			CHECK_EQ(view.at("game_over").at("scoreboard").size(), static_cast<size_t>(player_count));
			CHECK(!view.at("game_over").at("winners").empty());
			CHECK_EQ(view.at("round").get<int>(), view.at("total_rounds").get<int>());
			CHECK_EQ(view.at("options").value("use_royal_goods", !use_royal_goods), use_royal_goods);
			CHECK_EQ(view.at("options").value("hand_size", 0), hand_size);
			CHECK_EQ(view.at("options").value("remove_random", -1), remove_random);
			CHECK_EQ(view.at("options").value("quick_game", !quick_game), quick_game);
			CHECK_EQ(view.value("total_rounds", 0), expected_rounds);
			CHECK_EQ(view.value("round", 0), expected_rounds);
			CHECK_EQ(view.at("players").at(0).at("hand").size(), static_cast<size_t>(kTypeCount));
			for (int player = 0; player < player_count; ++player) {
				CHECK(view.at("players").at(player).at("stand").is_array());
				CHECK_EQ(view.at("players").at(player).at("stand").size(), static_cast<size_t>(kTypeCount));
				CHECK_EQ(view.at("players").at(player).at("contraband").size(), static_cast<size_t>(kTypeCount));
				CHECK_EQ(view.at("game_over").at("scoreboard").at(player).at("stand").size(), static_cast<size_t>(kTypeCount));
			}
			// Round count, round indices and Sheriff rotation (everyone serves
			// exactly expected_rounds / player_count times; quick game = once).
			std::array<int, kMaxPlayers> sheriff_visits{};
			int round_starts = 0;
			int round_draws = 0;
			int expected_round_index = 0;
			for (const json &event : EngineTestAccess::log(engine)) {
				const std::string kind = event.value("event", "");
				if (kind == "round_start") {
					round_starts++;
					expected_round_index++;
					CHECK_EQ(event.value("round", -1), expected_round_index);
					const int event_sheriff = event.value("sheriff", -1);
					CHECK_EQ(event_sheriff, (expected_round_index - 1) % player_count);
					if (event_sheriff >= 0 && event_sheriff < player_count) {
						sheriff_visits[event_sheriff]++;
					}
				} else if (kind == "round_draw") {
					round_draws++;
				}
			}
			CHECK_EQ(round_starts, expected_rounds);
			CHECK_EQ(round_draws, expected_rounds - 1);
			for (int player = 0; player < player_count; ++player) {
				CHECK_EQ(sheriff_visits[player], expected_rounds / player_count);
			}
			return;
		}
		if (phase == "market") {
			const int current = view.at("market").value("current", -1);
			CHECK(current >= 0);
			expect_ok(engine.apply_action(current, json{
					{"type", "market"}, {"set_aside", zero_counts()}, {"discard_pile", 0}}),
					"autoplay market");
			continue;
		}
		if (phase == "load") {
			bool acted = false;
			for (int player = 0; player < player_count; ++player) {
				const json &pj = view.at("players").at(player);
				if (player == view.value("sheriff", -1) || pj.value("bag_locked", true)) {
					continue;
				}
				json own = view_of(engine, player);
				CHECK_EQ(own.at("players").at(player).value("hand_count", -1), hand_size);
				const json &hand = own.at("players").at(player).at("hand");
				int chosen = -1;
				for (int type = 0; type < kTypeCount; ++type) {
					if (hand.at(type).get<int>() > 0) {
						chosen = type;
						break;
					}
				}
				CHECK(chosen >= 0);
				if (chosen < 0) {
					return;
				}
				expect_ok(engine.apply_action(player, json{
						{"type", "load_bag"}, {"cards", counts_json({{chosen, 1}})}}),
						"autoplay load");
				acted = true;
				break;
			}
			CHECK(acted);
			continue;
		}
		if (phase == "declaration") {
			const int current = view.at("declaration").value("current", -1);
			CHECK(current >= 0);
			json own = view_of(engine, current);
			const int count = own.at("players").at(current).value("bag_count", 0);
			CHECK(count > 0);
			expect_ok(engine.apply_action(current, json{
					{"type", "declare"}, {"goods", APPLE}, {"count", count}}),
					"autoplay declare");
			continue;
		}
		if (phase == "inspection") {
			if (!view.at("pending").is_null()) {
				std::cerr << "FAIL unexpected pending payment in autoplay\n";
				++g_failures;
				return;
			}
			const int sheriff = view.value("sheriff", -1);
			if (view.at("inspection").value("target", -1) == -1) {
				const json &unresolved = view.at("inspection").at("unresolved");
				CHECK(!unresolved.empty());
				if (unresolved.empty()) {
					return;
				}
				expect_ok(engine.apply_action(sheriff, json{
						{"type", "select_target"}, {"target", unresolved.at(0).get<int>()}}),
						"autoplay select");
			} else {
				expect_ok(engine.apply_action(sheriff, json{{"type", "pass"}}), "autoplay pass");
			}
			continue;
		}
		if (phase == "round_end") {
			expect_ok(engine.apply_action(view.value("sheriff", -1), json{{"type", "end_round"}}), "autoplay end round");
			continue;
		}
		CHECK(false);
		return;
	}
	CHECK(false);
}

int main() {
	test_setup();
	test_market_action();
	test_round_flow();
	test_inspection_truth_and_debt();
	test_inspection_lie();
	test_bribe_and_pass();
	test_pay_debt_rules();
	test_optional_config();
	test_royal_deck();
	test_hand_size_seven();
	test_catalog_and_views();
	test_royal_inspection();
	test_royal_bribe();
	test_royal_debt();
	test_royal_scoring();
	test_quick_game_config();
	test_scoring();
	test_full_game_autoplay(3);
	test_full_game_autoplay(4);
	test_full_game_autoplay(5);
	test_full_game_autoplay(3, true, 6, 0, 3003);
	test_full_game_autoplay(4, true, 6, 0, 3004);
	test_full_game_autoplay(5, true, 6, 0, 3005);
	test_full_game_autoplay(3, true, 7, 10, 3103);
	test_full_game_autoplay(4, true, 7, 10, 3104);
	test_full_game_autoplay(5, true, 7, 10, 3105);
	test_full_game_autoplay(3, false, 6, 0, 3203, true);
	test_full_game_autoplay(4, false, 6, 0, 3204, true);
	test_full_game_autoplay(5, false, 6, 0, 3205, true);
	test_full_game_autoplay(3, true, 7, 10, 3303, true);
	test_full_game_autoplay(4, true, 7, 10, 3304, true);
	test_full_game_autoplay(5, true, 7, 10, 3305, true);

	std::cout << "checks=" << g_checks << " failures=" << g_failures << "\n";
	return g_failures == 0 ? 0 : 1;
}
