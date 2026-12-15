#include "ndh_engine.h"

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
	return json::array({0, 0, 0, 0, 0, 0, 0, 0});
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
	const std::array<int, 8> expected_4p = {48, 36, 36, 24, 22, 21, 12, 5};
	const std::array<int, 8> expected_3p = {48, 36, 0, 24, 18, 16, 9, 5};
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
			CHECK_EQ(EngineTestAccess::player(engine, player).hand[0] + EngineTestAccess::player(engine, player).hand[1] +
						 EngineTestAccess::player(engine, player).hand[2] + EngineTestAccess::player(engine, player).hand[3] +
						 EngineTestAccess::player(engine, player).hand[4] + EngineTestAccess::player(engine, player).hand[5] +
						 EngineTestAccess::player(engine, player).hand[6] + EngineTestAccess::player(engine, player).hand[7],
					 6);
		}
		const std::array<int, 8> &expected = (count == 3) ? expected_3p : expected_4p;
		for (int type = 0; type < 8; ++type) {
			CHECK_EQ(EngineTestAccess::type_total(engine, type), expected[type]);
		}
		CHECK(view.at("players").at(0).contains("hand"));
		CHECK(view.at("players").at(0).at("hand").is_array());
		CHECK(view.at("players").at(1).at("hand").is_null());
	}

	Engine too_few;
	expect_fail(start_game(too_few, 2), "2p start");
	Engine too_many;
	expect_fail(start_game(too_many, 6), "6p start");
	Engine royal;
	expect_fail(royal.start_game(json{
			{"players", players_json(4)},
			{"seed", 1},
			{"use_royal_goods", true},
	}), "royal goods unsupported");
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
	CHECK_EQ(EngineTestAccess::player(engine, 2).hand[0] + EngineTestAccess::player(engine, 2).hand[1] +
					 EngineTestAccess::player(engine, 2).hand[2] + EngineTestAccess::player(engine, 2).hand[3] +
					 EngineTestAccess::player(engine, 2).hand[4] + EngineTestAccess::player(engine, 2).hand[5] +
					 EngineTestAccess::player(engine, 2).hand[6] + EngineTestAccess::player(engine, 2).hand[7],
			 6);
	CHECK_EQ(view_of(engine, 0).value("phase", ""), std::string("load"));
}

static int first_owned_type(const PlayerState &player) {
	for (int type = 0; type < 8; ++type) {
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
		CHECK_EQ(state.hand[0] + state.hand[1] + state.hand[2] + state.hand[3] + state.hand[4] + state.hand[5] + state.hand[6] + state.hand[7], 6);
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

static void test_full_game_autoplay(int player_count) {
	Engine engine;
	expect_ok(start_game(engine, player_count, 2024 + player_count, 0), "start autoplay " + std::to_string(player_count) + "p");
	int guard = 0;
	while (guard++ < 5000) {
		json view = view_of(engine, 0);
		const std::string phase = view.value("phase", "");
		if (phase == "game_over") {
			CHECK(view.contains("game_over"));
			CHECK_EQ(view.at("game_over").at("scoreboard").size(), static_cast<size_t>(player_count));
			CHECK(!view.at("game_over").at("winners").empty());
			CHECK_EQ(view.at("round").get<int>(), view.at("total_rounds").get<int>());
			for (int player = 0; player < player_count; ++player) {
				CHECK(view.at("players").at(player).at("stand").is_array());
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
				const json &hand = own.at("players").at(player).at("hand");
				int chosen = -1;
				for (int type = 0; type < 8; ++type) {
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
	test_scoring();
	test_full_game_autoplay(3);
	test_full_game_autoplay(4);
	test_full_game_autoplay(5);

	std::cout << "checks=" << g_checks << " failures=" << g_failures << "\n";
	return g_failures == 0 ? 0 : 1;
}
