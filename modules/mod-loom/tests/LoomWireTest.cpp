#include "LoomWire.h"
#include "LoomOutbox.h"

#include <gtest/gtest.h>

TEST(LoomWire, DecodesExistingCapabilitiesRequest)
{
    auto frame = LoomWire::Decode("AAM0x9\t2950\t");
    ASSERT_TRUE(frame);
    EXPECT_EQ(frame->opcode, 2950u);
    EXPECT_EQ(frame->body, "");
    EXPECT_EQ(LoomWire::Decode("AAM0x9\t2950")->opcode, 2950u);
}

TEST(LoomWire, AdvertisesDashboardAndReadOnlyWallet)
{
    EXPECT_EQ(LoomWire::CapabilitiesReply(), "1|loom_hub|wallet");
}

TEST(LoomWire, DecodesBodyWithoutLosingTabs)
{
    auto frame = LoomWire::Decode("AAM0x9\t2211\t12\t34");
    ASSERT_TRUE(frame);
    EXPECT_EQ(frame->opcode, 2211u);
    EXPECT_EQ(frame->body, "12\t34");
}

TEST(LoomWire, RejectsForeignAndPartialPrefixes)
{
    EXPECT_FALSE(LoomWire::Decode("XPHOT\t2950\t"));
    EXPECT_FALSE(LoomWire::Decode("AAM0x9X\t2950\t"));
    EXPECT_FALSE(LoomWire::Decode("AAM0x9"));
}

TEST(LoomWire, RejectsPartialOrOverflowingOpcodes)
{
    EXPECT_FALSE(LoomWire::Decode("AAM0x9\t2950X\t"));
    EXPECT_FALSE(LoomWire::Decode("AAM0x9\t\t"));
    EXPECT_FALSE(LoomWire::Decode("AAM0x9\t4294967296\t"));
    EXPECT_FALSE(LoomWire::Decode("AAM0x9\t-1\t"));
}

TEST(LoomWire, EnforcesClientFrameLimit)
{
    std::string wire = "AAM0x9\t2950\t";
    wire.append(243, 'x');
    EXPECT_TRUE(LoomWire::Decode(wire));
    wire.push_back('x');
    EXPECT_FALSE(LoomWire::Decode(wire));
}

TEST(LoomWire, ReassemblesOutOfOrderChunks)
{
    LoomWire::Reassembler reassembler;
    auto second = LoomWire::Decode("AAM0x9\t2211\t@00AF\t002/002\tworld");
    auto first = LoomWire::Decode("AAM0x9\t2211\t@00AF\t001/002\thello ");
    ASSERT_TRUE(second && first);
    EXPECT_FALSE(reassembler.Accept(17, *second, 1000));
    auto assembled = reassembler.Accept(17, *first, 1001);
    ASSERT_TRUE(assembled);
    EXPECT_EQ(assembled->opcode, 2211u);
    EXPECT_EQ(assembled->body, "hello world");
}

TEST(LoomWire, DoesNotMixPlayersOrExpiredChunks)
{
    LoomWire::Reassembler reassembler;
    auto first = LoomWire::Decode("AAM0x9\t2211\t@00AF\t001/002\thello ");
    auto second = LoomWire::Decode("AAM0x9\t2211\t@00AF\t002/002\tworld");
    ASSERT_TRUE(first && second);
    EXPECT_FALSE(reassembler.Accept(17, *first, 1000));
    EXPECT_FALSE(reassembler.Accept(18, *second, 1001));
    EXPECT_FALSE(reassembler.Accept(17, *second, 31002));
    auto complete = reassembler.Accept(17, *first, 31003);
    ASSERT_TRUE(complete);
    EXPECT_EQ(complete->body, "hello world");
}

TEST(LoomWire, QueuesLargeReplyInPacedChunks)
{
    LoomWire::Outbox outbox;
    std::string body(400, 'x');
    ASSERT_TRUE(outbox.Queue(17, 2950, body));
    auto firstBatch = outbox.Drain(1);
    auto secondBatch = outbox.Drain(8);
    ASSERT_EQ(firstBatch.size(), 1u);
    ASSERT_EQ(secondBatch.size(), 2u);
    LoomWire::Reassembler reassembler;
    EXPECT_FALSE(reassembler.Accept(17, *LoomWire::Decode(firstBatch[0].wire), 1000));
    EXPECT_FALSE(reassembler.Accept(17, *LoomWire::Decode(secondBatch[0].wire), 1001));
    auto completed = reassembler.Accept(17, *LoomWire::Decode(secondBatch[1].wire), 1002);
    ASSERT_TRUE(completed);
    EXPECT_EQ(completed->body, body);
}

TEST(LoomWire, PrunesIdleChunkState)
{
    LoomWire::Reassembler reassembler;
    auto first = LoomWire::Decode("AAM0x9\t2211\t@00AF\t001/002\thello ");
    auto second = LoomWire::Decode("AAM0x9\t2211\t@00AF\t002/002\tworld");
    ASSERT_TRUE(first && second);
    EXPECT_FALSE(reassembler.Accept(17, *first, 1000));
    reassembler.Prune(31001);
    EXPECT_FALSE(reassembler.Accept(17, *second, 31002));
}
