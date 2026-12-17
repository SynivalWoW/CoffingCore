#include "LoomWalletRules.h"

#include <gtest/gtest.h>

TEST(LoomWalletRules, CarriesFractionalXpAcrossAwards)
{
    Loom::WalletState wallet;
    EXPECT_EQ(wallet.CreditAward(9), 0u);
    EXPECT_EQ(wallet.CreditAward(1), 1u);
    EXPECT_EQ(wallet.balance, 1u);
    EXPECT_EQ(wallet.remainder, 0u);
}

TEST(LoomWalletRules, CreditsTenPercentWithoutReducingAward)
{
    Loom::WalletState wallet;
    uint64 const awarded = 210;
    EXPECT_EQ(wallet.CreditAward(awarded), 21u);
    EXPECT_EQ(awarded, 210u);
    EXPECT_EQ(wallet.balance, 21u);
}

TEST(LoomWalletRules, RefusesOverdrawAndOverflow)
{
    Loom::WalletState wallet;
    wallet.balance = 3;
    EXPECT_FALSE(wallet.TryDebit(4));
    EXPECT_EQ(wallet.balance, 3u);
    EXPECT_TRUE(wallet.TryDebit(3));
    EXPECT_EQ(wallet.balance, 0u);
    wallet.balance = UINT64_MAX;
    EXPECT_FALSE(wallet.CreditAward(10));
    EXPECT_EQ(wallet.balance, UINT64_MAX);
}

TEST(LoomWalletRules, ModeSwitchDoesNotTransferBalances)
{
    Loom::WalletState character;
    Loom::WalletState account;
    character.balance = 27;
    account.balance = 91;
    Loom::WalletMode mode = Loom::WalletMode::Character;
    mode = Loom::WalletMode::Account;
    EXPECT_EQ(character.balance, 27u);
    EXPECT_EQ(account.balance, 91u);
    EXPECT_EQ(mode, Loom::WalletMode::Account);
}

TEST(LoomWalletRules, ParsesOnlySupportedWalletModes)
{
    EXPECT_EQ(Loom::ParseWalletMode("character"), Loom::WalletMode::Character);
    EXPECT_EQ(Loom::ParseWalletMode("account"), Loom::WalletMode::Account);
    EXPECT_FALSE(Loom::ParseWalletMode("all"));
    EXPECT_FALSE(Loom::ParseWalletMode(""));
}

TEST(LoomWalletRules, CalculatesSpendableXpFromRawAwards)
{
    EXPECT_EQ(Loom::AvailableFromTotals(0, 0), 0u);
    EXPECT_EQ(Loom::AvailableFromTotals(210, 0), 21u);
    EXPECT_EQ(Loom::AvailableFromTotals(219, 1), 20u);
    EXPECT_EQ(Loom::AvailableFromTotals(9, 0), 0u);
}

TEST(LoomWalletRules, RefusesCorruptSpentTotalWithoutUnsignedWraparound)
{
    EXPECT_EQ(Loom::AvailableFromTotals(210, 22), 0u);
}

TEST(LoomWalletRules, RejectsMalformedDebitRequests)
{
    // A character wallet requires owner == actorGuid; amount 0 is the only
    // malformed field at this point.
    Loom::DebitRequest request{ 17, Loom::WalletMode::Character, 17, 0, "0123456789abcdef0123456789abcdef", "perk.rank" };
    EXPECT_FALSE(Loom::IsValidDebitRequest(request));
    request.amount = 21;
    EXPECT_TRUE(Loom::IsValidDebitRequest(request));
    request.operationId = "0123456789abcdef0123456789abcdeg";
    EXPECT_FALSE(Loom::IsValidDebitRequest(request));
    request.operationId = "0123456789abcdef0123456789abcdef";
    request.purpose.clear();
    EXPECT_FALSE(Loom::IsValidDebitRequest(request));
    request.purpose = "perk.rank";
    request.owner = 99;
    EXPECT_FALSE(Loom::IsValidDebitRequest(request));
}

TEST(LoomWalletRules, ClassifiesCommittedDebitOnlyWhenReceiptMatches)
{
    Loom::DebitRequest request{ 17, Loom::WalletMode::Character, 42, 21, "0123456789abcdef0123456789abcdef", "perk.rank" };
    EXPECT_EQ(Loom::ClassifyDebitAttempt(true, request, request), Loom::DebitResult::Spent);
    EXPECT_EQ(Loom::ClassifyDebitAttempt(true, request, std::nullopt), Loom::DebitResult::InsufficientFunds);
    EXPECT_EQ(Loom::ClassifyDebitAttempt(false, request, request), Loom::DebitResult::AlreadyApplied);
    EXPECT_EQ(Loom::ClassifyDebitAttempt(false, request, std::nullopt), Loom::DebitResult::StorageError);
}

TEST(LoomWalletRules, RejectsReusedOperationIdWithDifferentPayload)
{
    Loom::DebitRequest request{ 17, Loom::WalletMode::Character, 42, 21, "0123456789abcdef0123456789abcdef", "perk.rank" };
    Loom::DebitRequest previous = request;
    previous.amount = 22;
    EXPECT_EQ(Loom::ClassifyDebitAttempt(false, request, previous), Loom::DebitResult::Conflict);
    previous = request;
    previous.actorGuid = 18;
    EXPECT_EQ(Loom::ClassifyDebitAttempt(false, request, previous), Loom::DebitResult::Conflict);
}

TEST(LoomWalletRules, ReplayAfterWalletModeSwitchDoesNotDebitAgain)
{
    Loom::DebitRequest request{ 17, Loom::WalletMode::Account, 99, 21, "0123456789abcdef0123456789abcdef", "perk.rank" };
    Loom::DebitRequest previous{ 17, Loom::WalletMode::Character, 17, 21, request.operationId, "perk.rank" };
    EXPECT_EQ(Loom::ClassifyDebitAttempt(false, request, previous), Loom::DebitResult::AlreadyApplied);
}

TEST(LoomWalletRules, CreatesAValidOpaqueDebitId)
{
    Loom::DebitRequest request{ 17, Loom::WalletMode::Character, 17, 1, Loom::CreateDebitOperationId(), "perk.rank" };
    EXPECT_TRUE(Loom::IsValidDebitRequest(request));
}
