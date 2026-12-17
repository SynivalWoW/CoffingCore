#include "LoomCheckpointRequest.h"

#include <gtest/gtest.h>

TEST(LoomCheckpointRequest, AcceptsOnlyCanonicalPositiveDecimalId)
{
    EXPECT_EQ(Loom::ParseCheckpointRequest("100006"), 100006u);
    EXPECT_EQ(Loom::ParseCheckpointRequest("10020"), 10020u);
    EXPECT_FALSE(Loom::ParseCheckpointRequest("").has_value());
    EXPECT_FALSE(Loom::ParseCheckpointRequest("0").has_value());
    EXPECT_FALSE(Loom::ParseCheckpointRequest("010020").has_value());
    EXPECT_FALSE(Loom::ParseCheckpointRequest("10020\t1").has_value());
    EXPECT_FALSE(Loom::ParseCheckpointRequest("+10020").has_value());
    EXPECT_FALSE(Loom::ParseCheckpointRequest("4294967296").has_value());
}
