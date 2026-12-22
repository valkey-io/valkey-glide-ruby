# frozen_string_literal: true

module Lint
  module SortedSetCommands
    def test_zadd
      assert_equal 0, r.zcard("foo")
      assert_equal true, r.zadd("foo", 1, "s1")
      assert_equal false, r.zadd("foo", 1, "s1")
      assert_equal 1, r.zcard("foo")
      r.del "foo"

      # XX option
      assert_equal 0, r.zcard("foo")
      assert_equal false, r.zadd("foo", 1, "s1", xx: true)
      r.zadd("foo", 1, "s1")
      assert_equal false, r.zadd("foo", 2, "s1", xx: true)
      assert_equal 2, r.zscore("foo", "s1")
      r.del "foo"

      # NX option
      assert_equal 0, r.zcard("foo")
      assert_equal true, r.zadd("foo", 1, "s1", nx: true)
      assert_equal false, r.zadd("foo", 2, "s1", nx: true)
      assert_equal 1, r.zscore("foo", "s1")
      assert_equal 1, r.zcard("foo")
      r.del "foo"

      # CH option
      assert_equal 0, r.zcard("foo")
      assert_equal true, r.zadd("foo", 1, "s1", ch: true)
      assert_equal false, r.zadd("foo", 1, "s1", ch: true)
      assert_equal true, r.zadd("foo", 2, "s1", ch: true)
      assert_equal 1, r.zcard("foo")
      r.del "foo"

      # INCR option
      assert_equal 1.0, r.zadd("foo", 1, "s1", incr: true)
      assert_equal 11.0, r.zadd("foo", 10, "s1", incr: true)
      assert_equal(-Float::INFINITY, r.zadd("bar", "-inf", "s1", incr: true))
      assert_equal(+Float::INFINITY, r.zadd("bar", "+inf", "s2", incr: true))
      r.del 'foo'
      r.del 'bar'

      # Incompatible options combination
      assert_raises(Valkey::CommandError) { r.zadd("foo", 1, "s1", xx: true, nx: true) }
    end

    def test_zadd_keywords
      target_version "6.2" do
        # LT option
        r.zadd("foo", 2, "s1")

        r.zadd("foo", 3, "s1", lt: true)
        assert_equal 2.0, r.zscore("foo", "s1")

        r.zadd("foo", 1, "s1", lt: true)
        assert_equal 1.0, r.zscore("foo", "s1")

        assert_equal true, r.zadd("foo", 3, "s2", lt: true) # adds new member
        r.del "foo"

        # GT option
        r.zadd("foo", 2, "s1")

        r.zadd("foo", 1, "s1", gt: true)
        assert_equal 2.0, r.zscore("foo", "s1")

        r.zadd("foo", 3, "s1", gt: true)
        assert_equal 3.0, r.zscore("foo", "s1")

        assert_equal true, r.zadd("foo", 1, "s2", gt: true) # adds new member
        r.del "foo"

        # Incompatible options combination
        assert_raises(Valkey::CommandError) { r.zadd("foo", 1, "s1", nx: true, gt: true) }
      end
    end

    def test_variadic_zadd
      # Non-nested array with pairs
      assert_equal 0, r.zcard("foo")

      assert_equal 2, r.zadd("foo", [1, "s1", 2, "s2"])
      assert_equal 2, r.zcard("foo")

      assert_equal 1, r.zadd("foo", [4, "s1", 5, "s2", 6, "s3"])
      assert_equal 3, r.zcard("foo")

      r.del "foo"

      # Nested array with pairs
      assert_equal 0, r.zcard("foo")

      assert_equal 2, r.zadd("foo", [[1, "s1"], [2, "s2"]])
      assert_equal 2, r.zcard("foo")

      assert_equal 1, r.zadd("foo", [[4, "s1"], [5, "s2"], [6, "s3"]])
      assert_equal 3, r.zcard("foo")

      r.del "foo"

      # Empty array
      assert_equal 0, r.zcard("foo")

      assert_equal 0, r.zadd("foo", [])
      assert_equal 0, r.zcard("foo")

      r.del "foo"

      # Wrong number of arguments
      assert_raises(Valkey::CommandError) { r.zadd("foo", ["bar"]) }
      assert_raises(Valkey::CommandError) { r.zadd("foo", %w[bar qux zap]) }

      # XX option
      assert_equal 0, r.zcard("foo")
      assert_equal 0, r.zadd("foo", [1, "s1", 2, "s2"], xx: true)
      r.zadd("foo", [1, "s1", 2, "s2"])
      assert_equal 0, r.zadd("foo", [2, "s1", 3, "s2", 4, "s3"], xx: true)
      assert_equal 2, r.zscore("foo", "s1")
      assert_equal 3, r.zscore("foo", "s2")
      assert_nil r.zscore("foo", "s3")
      assert_equal 2, r.zcard("foo")
      r.del "foo"

      # NX option
      assert_equal 0, r.zcard("foo")
      assert_equal 2, r.zadd("foo", [1, "s1", 2, "s2"], nx: true)
      assert_equal 1, r.zadd("foo", [2, "s1", 3, "s2", 4, "s3"], nx: true)
      assert_equal 1, r.zscore("foo", "s1")
      assert_equal 2, r.zscore("foo", "s2")
      assert_equal 4, r.zscore("foo", "s3")
      assert_equal 3, r.zcard("foo")
      r.del "foo"

      # CH option
      assert_equal 0, r.zcard("foo")
      assert_equal 2, r.zadd("foo", [1, "s1", 2, "s2"], ch: true)
      assert_equal 2, r.zadd("foo", [1, "s1", 3, "s2", 4, "s3"], ch: true)
      assert_equal 3, r.zcard("foo")
      r.del "foo"

      # INCR option
      assert_equal 1.0, r.zadd("foo", [1, "s1"], incr: true)
      assert_equal 11.0, r.zadd("foo", [10, "s1"], incr: true)
      assert_equal(-Float::INFINITY, r.zadd("bar", ["-inf", "s1"], incr: true))
      assert_equal(+Float::INFINITY, r.zadd("bar", ["+inf", "s2"], incr: true))
      assert_raises(Valkey::CommandError) { r.zadd("foo", [1, "s1", 2, "s2"], incr: true) }
      r.del 'foo'
      r.del 'bar'

      # Incompatible options combination
      assert_raises(Valkey::CommandError) { r.zadd("foo", [1, "s1"], xx: true, nx: true) }
    end

    def test_variadic_zadd_keywords
      target_version "6.2" do
        # LT option
        r.zadd("foo", 2, "s1")

        assert_equal 1, r.zadd("foo", [3, "s1", 2, "s2"], lt: true, ch: true)
        assert_equal 2.0, r.zscore("foo", "s1")

        assert_equal 1, r.zadd("foo", [1, "s1"], lt: true, ch: true)

        r.del "foo"

        # GT option
        r.zadd("foo", 2, "s1")

        assert_equal 1, r.zadd("foo", [1, "s1", 2, "s2"], gt: true, ch: true)
        assert_equal 2.0, r.zscore("foo", "s1")

        assert_equal 1, r.zadd("foo", [3, "s1"], gt: true, ch: true)

        r.del "foo"
      end
    end

    def test_zrem
      r.zadd("foo", 1, "s1")
      r.zadd("foo", 2, "s2")

      assert_equal 2, r.zcard("foo")
      assert_equal true, r.zrem("foo", "s1")
      assert_equal false, r.zrem("foo", "s1")
      assert_equal 1, r.zcard("foo")
    end

    def test_variadic_zrem
      r.zadd("foo", 1, "s1")
      r.zadd("foo", 2, "s2")
      r.zadd("foo", 3, "s3")

      assert_equal 3, r.zcard("foo")

      assert_equal 0, r.zrem("foo", [])
      assert_equal 3, r.zcard("foo")

      assert_equal 1, r.zrem("foo", %w[s1 aaa])
      assert_equal 2, r.zcard("foo")

      assert_equal 0, r.zrem("foo", %w[bbb ccc ddd])
      assert_equal 2, r.zcard("foo")

      assert_equal 1, r.zrem("foo", %w[eee s3])
      assert_equal 1, r.zcard("foo")
    end

    def test_zincrby
      rv = r.zincrby "foo", 1, "s1"
      assert_equal 1.0, rv

      rv = r.zincrby "foo", 10, "s1"
      assert_equal 11.0, rv

      rv = r.zincrby "bar", "-inf", "s1"
      assert_equal(-Float::INFINITY, rv)

      rv = r.zincrby "bar", "+inf", "s2"
      assert_equal(+Float::INFINITY, rv)
    end

    def test_zrank
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"

      assert_equal 2, r.zrank("foo", "s3")
      target_version "7.2" do
        assert_equal [2, 3], r.zrank("foo", "s3", with_score: true)
        assert_equal [2, 3], r.zrank("foo", "s3", withscore: true)
      end
    end

    def test_zrevrank
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"

      assert_equal 0, r.zrevrank("foo", "s3")
      target_version "7.2" do
        assert_equal [0, 3], r.zrevrank("foo", "s3", with_score: true)
        assert_equal [0, 3], r.zrevrank("foo", "s3", withscore: true)
      end
    end

    def test_zrange
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"

      assert_equal %w[s1 s2], r.zrange("foo", 0, 1)
      assert_equal [["s1", 1.0], ["s2", 2.0]], r.zrange("foo", 0, 1, with_scores: true)
      assert_equal [["s1", 1.0], ["s2", 2.0]], r.zrange("foo", 0, 1, withscores: true)

      r.zadd "bar", "-inf", "s1"
      r.zadd "bar", "+inf", "s2"
      assert_equal [["s1", -Float::INFINITY], ["s2", +Float::INFINITY]], r.zrange("bar", 0, 1, with_scores: true)
      assert_equal [["s1", -Float::INFINITY], ["s2", +Float::INFINITY]], r.zrange("bar", 0, 1, withscores: true)
    end

    def test_zrange_with_byscore
      target_version("6.2") do
        r.zadd "foo", 1, "s1"
        r.zadd "foo", 2, "s2"
        r.zadd "foo", 3, "s3"

        assert_equal %w[s2 s3], r.zrange("foo", 2, 3, byscore: true)
        assert_equal %w[s2 s1], r.zrange("foo", 2, 1, byscore: true, rev: true)
      end
    end

    def test_zrange_with_bylex
      target_version("6.2") do
        r.zadd "foo", 0, "aaren"
        r.zadd "foo", 0, "abagael"
        r.zadd "foo", 0, "abby"
        r.zadd "foo", 0, "abbygail"

        assert_equal %w[aaren abagael abby abbygail], r.zrange("foo", "[a", "[a\xff", bylex: true)
        assert_equal %w[aaren abagael], r.zrange("foo", "[a", "[a\xff", bylex: true, limit: [0, 2])
        assert_equal %w[abby abbygail], r.zrange("foo", "(abb", "(abb\xff", bylex: true)
        assert_equal %w[abbygail], r.zrange("foo", "(abby", "(abby\xff", bylex: true)
      end
    end

    def test_zrangestore
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd "foo", 1, "s1"
        r.zadd "foo", 2, "s2"
        r.zadd "foo", 3, "s3"

        assert_equal 2, r.zrangestore("bar", "foo", 0, 1)
        assert_equal %w[s1 s2], r.zrange("bar", 0, -1)

        assert_equal 2, r.zrangestore("baz", "foo", 2, 3, by_score: true)
        assert_equal %w[s2 s3], r.zrange("baz", 0, -1)
      end
    end

    def test_zcard
      assert_equal 0, r.zcard("foo")

      r.zadd "foo", 1, "s1"

      assert_equal 1, r.zcard("foo")
    end

    def test_zscore
      r.zadd "foo", 1, "s1"

      assert_equal 1.0, r.zscore("foo", "s1")

      assert_nil r.zscore("foo", "s2")
      assert_nil r.zscore("bar", "s1")

      r.zadd "bar", "-inf", "s1"
      r.zadd "bar", "+inf", "s2"
      assert_equal(-Float::INFINITY, r.zscore("bar", "s1"))
      assert_equal(+Float::INFINITY, r.zscore("bar", "s2"))
    end

    def test_zmscore
      target_version("6.2") do
        r.zadd "foo", 1, "s1"

        assert_equal [1.0], r.zmscore("foo", "s1")
        assert_equal [nil], r.zmscore("foo", "s2")

        r.zadd "foo", "-inf", "s2"
        r.zadd "foo", "+inf", "s3"
        assert_equal [1.0, nil], r.zmscore("foo", "s1", "s4")
        assert_equal [-Float::INFINITY, +Float::INFINITY], r.zmscore("foo", "s2", "s3")
      end
    end

    def test_zremrangebyrank
      r.zadd "foo", 10, "s1"
      r.zadd "foo", 20, "s2"
      r.zadd "foo", 30, "s3"
      r.zadd "foo", 40, "s4"

      assert_equal 3, r.zremrangebyrank("foo", 1, 3)
      assert_equal ["s1"], r.zrange("foo", 0, -1)
    end

    def test_zremrangebyscore
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"
      r.zadd "foo", 4, "s4"

      assert_equal 3, r.zremrangebyscore("foo", 2, 4)
      assert_equal ["s1"], r.zrange("foo", 0, -1)
    end

    def test_zpopmax
      r.zadd('foo', %w[0 a 1 b 2 c 3 d])
      assert_equal ['d', 3.0], r.zpopmax('foo')
      assert_equal [['c', 2.0], ['b', 1.0]], r.zpopmax('foo', 2)
      assert_equal [['a', 0.0]], r.zrange('foo', 0, -1, with_scores: true)
    end

    def test_zpopmin
      r.zadd('foo', %w[0 a 1 b 2 c 3 d])
      assert_equal ['a', 0.0], r.zpopmin('foo')
      assert_equal [['b', 1.0], ['c', 2.0]], r.zpopmin('foo', 2)
      assert_equal [['d', 3.0]], r.zrange('foo', 0, -1, with_scores: true)
    end

    def test_zlexcount
      r.zadd 'foo', 0, 'aaren'
      r.zadd 'foo', 0, 'abagael'
      r.zadd 'foo', 0, 'abby'
      r.zadd 'foo', 0, 'abbygail'

      assert_equal 4, r.zlexcount('foo', '[a', "[a\xff")
      assert_equal 4, r.zlexcount('foo', '[aa', "[ab\xff")
      assert_equal 3, r.zlexcount('foo', '(aaren', "[ab\xff")
      assert_equal 2, r.zlexcount('foo', '[aba', '(abbygail')
      assert_equal 1, r.zlexcount('foo', '(aaren', '(abby')
    end

    def test_zcount
      r.zadd 'foo', 1, 's1'
      r.zadd 'foo', 2, 's2'
      r.zadd 'foo', 3, 's3'

      assert_equal 2, r.zcount('foo', 2, 3)
    end

    def test_zunion
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'bar', 3, 's1'
        r.zadd 'bar', 5, 's3'

        assert_equal %w[s2 s1 s3], r.zunion('foo', 'bar')
        assert_equal [['s2', 2.0], ['s1', 4.0], ['s3', 5.0]], r.zunion('foo', 'bar', with_scores: true)
      end
    end

    def test_zunion_with_weights
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'foo', 3, 's3'
        r.zadd 'bar', 20, 's2'
        r.zadd 'bar', 30, 's3'
        r.zadd 'bar', 100, 's4'

        assert_equal %w[s1 s2 s3 s4], r.zunion('foo', 'bar')
        assert_equal [['s1', 1.0], ['s2', 22.0], ['s3', 33.0], ['s4', 100.0]], r.zunion('foo', 'bar', with_scores: true)

        assert_equal %w[s1 s2 s3 s4], r.zunion('foo', 'bar', weights: [10, 1])
        assert_equal [['s1', 10.0], ['s2', 40.0], ['s3', 60.0], ['s4', 100.0]],
                     r.zunion('foo', 'bar', weights: [10, 1], with_scores: true)
      end
    end

    def test_zunion_with_aggregate
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 20, 's2'
        r.zadd 'foo', 3, 's3'
        r.zadd 'bar', 2, 's2'
        r.zadd 'bar', 30, 's3'
        r.zadd 'bar', 100, 's4'

        assert_equal %w[s1 s2 s3 s4], r.zunion('foo', 'bar', aggregate: :min)
        assert_equal [['s1', 1.0], ['s2', 2.0], ['s3', 3.0], ['s4', 100.0]],
                     r.zunion('foo', 'bar', aggregate: :min, with_scores: true)

        assert_equal %w[s1 s2 s3 s4], r.zunion('foo', 'bar', aggregate: :max)
        assert_equal [['s1', 1.0], ['s2', 20.0], ['s3', 30.0], ['s4', 100.0]],
                     r.zunion('foo', 'bar', aggregate: :max, with_scores: true)
      end
    end

    def test_zunionstore
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'bar', 2, 's2'
      r.zadd 'foo', 3, 's3'
      r.zadd 'bar', 4, 's4'

      assert_equal 4, r.zunionstore('foobar', %w[foo bar])
      assert_equal %w[s1 s2 s3 s4], r.zrange('foobar', 0, -1)
    end

    def test_zunionstore_with_weights
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'foo', 3, 's3'
      r.zadd 'bar', 20, 's2'
      r.zadd 'bar', 40, 's4'

      assert_equal 4, r.zunionstore('foobar', %w[foo bar])
      assert_equal %w[s1 s3 s2 s4], r.zrange('foobar', 0, -1)

      assert_equal 4, r.zunionstore('foobar', %w[foo bar], weights: [10, 1])
      assert_equal %w[s1 s2 s3 s4], r.zrange('foobar', 0, -1)
    end

    def test_zunionstore_with_aggregate
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'foo', 2, 's2'
      r.zadd 'bar', 4, 's2'
      r.zadd 'bar', 3, 's3'

      assert_equal 3, r.zunionstore('foobar', %w[foo bar])
      assert_equal %w[s1 s3 s2], r.zrange('foobar', 0, -1)

      assert_equal 3, r.zunionstore('foobar', %w[foo bar], aggregate: :min)
      assert_equal %w[s1 s2 s3], r.zrange('foobar', 0, -1)

      assert_equal 3, r.zunionstore('foobar', %w[foo bar], aggregate: :max)
      assert_equal %w[s1 s3 s2], r.zrange('foobar', 0, -1)
    end

    def test_zunionstore_expand
      r.zadd('{1}foo', %w[0 a 1 b 2 c])
      r.zadd('{1}bar', %w[0 c 1 d 2 e])
      assert_equal 5, r.zunionstore('{1}baz', %w[{1}foo {1}bar])
    end

    def test_zdiff
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'bar', 3, 's1'
        r.zadd 'bar', 5, 's3'

        assert_equal [], r.zdiff('foo', 'foo')
        assert_equal %w[s1 s2], r.zdiff('foo')

        assert_equal ['s2'], r.zdiff('foo', 'bar')
        assert_equal [['s2', 2.0]], r.zdiff('foo', 'bar', with_scores: true)
      end
    end

    def test_zdiffstore
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'bar', 3, 's1'
        r.zadd 'bar', 5, 's3'

        assert_equal 0, r.zdiffstore('baz', %w[foo foo])
        assert_equal 2, r.zdiffstore('baz', ['foo'])
        assert_equal %w[s1 s2], r.zrange('baz', 0, -1)

        assert_equal 1, r.zdiffstore('baz', %w[foo bar])
        assert_equal ['s2'], r.zrange('baz', 0, -1)
      end
    end

    def test_zinter
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'bar', 2, 's1'
        r.zadd 'foo', 3, 's3'
        r.zadd 'bar', 4, 's4'

        assert_equal ['s1'], r.zinter('foo', 'bar')
        assert_equal [['s1', 3.0]], r.zinter('foo', 'bar', with_scores: true)
      end
    end

    def test_zinter_with_weights
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'foo', 3, 's3'
        r.zadd 'bar', 20, 's2'
        r.zadd 'bar', 30, 's3'
        r.zadd 'bar', 40, 's4'

        assert_equal %w[s2 s3], r.zinter('foo', 'bar')
        assert_equal [['s2', 22.0], ['s3', 33.0]], r.zinter('foo', 'bar', with_scores: true)

        assert_equal %w[s2 s3], r.zinter('foo', 'bar', weights: [10, 1])
        assert_equal [['s2', 40.0], ['s3', 60.0]], r.zinter('foo', 'bar', weights: [10, 1], with_scores: true)
      end
    end

    def test_zinter_with_aggregate
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      target_version("6.2") do
        r.zadd 'foo', 1, 's1'
        r.zadd 'foo', 2, 's2'
        r.zadd 'foo', 3, 's3'
        r.zadd 'bar', 20, 's2'
        r.zadd 'bar', 30, 's3'
        r.zadd 'bar', 40, 's4'

        assert_equal %w[s2 s3], r.zinter('foo', 'bar')
        assert_equal [['s2', 22.0], ['s3', 33.0]], r.zinter('foo', 'bar', with_scores: true)

        assert_equal %w[s2 s3], r.zinter('foo', 'bar', aggregate: :min)
        assert_equal [['s2', 2.0], ['s3', 3.0]], r.zinter('foo', 'bar', aggregate: :min, with_scores: true)

        assert_equal %w[s2 s3], r.zinter('foo', 'bar', aggregate: :max)
        assert_equal [['s2', 20.0], ['s3', 30.0]], r.zinter('foo', 'bar', aggregate: :max, with_scores: true)
      end
    end

    def test_zinterstore
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'bar', 2, 's1'
      r.zadd 'foo', 3, 's3'
      r.zadd 'bar', 4, 's4'

      assert_equal 1, r.zinterstore('foobar', %w[foo bar])
      assert_equal ['s1'], r.zrange('foobar', 0, -1)
    end

    def test_zinterstore_with_weights
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'foo', 2, 's2'
      r.zadd 'foo', 3, 's3'
      r.zadd 'bar', 20, 's2'
      r.zadd 'bar', 30, 's3'
      r.zadd 'bar', 40, 's4'

      assert_equal 2, r.zinterstore('foobar', %w[foo bar])
      assert_equal %w[s2 s3], r.zrange('foobar', 0, -1)

      assert_equal 2, r.zinterstore('foobar', %w[foo bar], weights: [10, 1])
      assert_equal %w[s2 s3], r.zrange('foobar', 0, -1)

      assert_equal 40.0, r.zscore('foobar', 's2')
      assert_equal 60.0, r.zscore('foobar', 's3')
    end

    def test_zinterstore_with_aggregate
      # Uses foo/bar keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?

      r.zadd 'foo', 1, 's1'
      r.zadd 'foo', 2, 's2'
      r.zadd 'foo', 3, 's3'
      r.zadd 'bar', 20, 's2'
      r.zadd 'bar', 30, 's3'
      r.zadd 'bar', 40, 's4'

      assert_equal 2, r.zinterstore('foobar', %w[foo bar])
      assert_equal %w[s2 s3], r.zrange('foobar', 0, -1)
      assert_equal 22.0, r.zscore('foobar', 's2')
      assert_equal 33.0, r.zscore('foobar', 's3')

      assert_equal 2, r.zinterstore('foobar', %w[foo bar], aggregate: :min)
      assert_equal %w[s2 s3], r.zrange('foobar', 0, -1)
      assert_equal 2.0, r.zscore('foobar', 's2')
      assert_equal 3.0, r.zscore('foobar', 's3')

      assert_equal 2, r.zinterstore('foobar', %w[foo bar], aggregate: :max)
      assert_equal %w[s2 s3], r.zrange('foobar', 0, -1)
      assert_equal 20.0, r.zscore('foobar', 's2')
      assert_equal 30.0, r.zscore('foobar', 's3')
    end

    def test_zinterstore_expand
      r.zadd '{1}foo', %w[0 s1 1 s2 2 s3]
      r.zadd '{1}bar', %w[0 s3 1 s4 2 s5]
      assert_equal 1, r.zinterstore('{1}baz', %w[{1}foo {1}bar], weights: [2.0, 3.0])
    end

    def test_zscan
      r.zadd('foo', %w[0 a 1 b 2 c])
      expected = ['0', [['a', 0.0], ['b', 1.0], ['c', 2.0]]]
      assert_equal expected, r.zscan('foo', 0)
    end

    def test_bzmpop
      # BZMPOP was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      result = r.bzmpop(0.1, "key1", modifier: "MAX", count: 2)
      assert_equal "key1", result[0]
      assert_equal 2, result[1].length
      assert_equal "c", result[1][0][0]
      assert_equal 3.0, result[1][0][1]
    end

    def test_bzpopmax
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      result = r.bzpopmax("key1", timeout: 0.1)
      assert_equal "key1", result[0]
      assert_equal "c", result[1]
      assert_equal 3.0, result[2]
    end

    def test_bzpopmin
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      result = r.bzpopmin("key1", timeout: 0.1)
      assert_equal "key1", result[0]
      assert_equal "a", result[1]
      assert_equal 1.0, result[2]
    end

    def test_zintercard
      # Uses key1/key2 keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?
      # ZINTERCARD was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")

      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])
      r.zadd("key2", [[1, "b"], [2, "c"], [3, "d"]])

      assert_equal 2, r.zintercard("key1", "key2")
    end

    def test_zintercard_with_limit
      # Uses key1/key2 keys across different hash slots
      skip("Cross-slot operation not supported in cluster mode") if cluster_mode?
      # ZINTERCARD was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")

      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])
      r.zadd("key2", [[1, "b"], [2, "c"], [3, "d"]])

      assert_equal 1, r.zintercard("key1", "key2", limit: 1)
    end

    def test_zmpop
      # ZMPOP was introduced in Redis 7.0.
      # Skipped on Redis 6.2 and earlier versions.
      omit_version("7.0")
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      result = r.zmpop("key1", modifier: "MAX", count: 2)
      assert_equal "key1", result[0]
      assert_equal 2, result[1].length
      assert_equal "c", result[1][0][0]
      assert_equal 3.0, result[1][0][1]
    end

    def test_zrandmember
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      member = r.zrandmember("key1")
      assert_includes %w[a b c], member
    end

    def test_zrandmember_with_count
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      members = r.zrandmember("key1", 2)
      assert_equal 2, members.length
      members.each { |member| assert_includes %w[a b c], member }
    end

    def test_zrandmember_with_scores
      r.zadd("key1", [[1, "a"], [2, "b"], [3, "c"]])

      result = r.zrandmember("key1", 2, with_scores: true)
      assert_kind_of Array, result
      assert result.length.between?(1, 2)

      result.each do |member, score|
        assert_includes %w[a b c], member
        assert_kind_of Float, score
      end
    end

    def test_zremrangebylex
      r.zadd("key1", [[0, "a"], [0, "b"], [0, "c"], [0, "d"]])

      assert_equal 2, r.zremrangebylex("key1", "[a", "[b")
      assert_equal %w[c d], r.zrange("key1", 0, -1)
    end

    def test_zrevrange
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"

      assert_equal %w[s3 s2], r.zrevrange("foo", 0, 1)
      assert_equal [["s3", 3.0], ["s2", 2.0]], r.zrevrange("foo", 0, 1, with_scores: true)
      assert_equal [["s3", 3.0], ["s2", 2.0]], r.zrevrange("foo", 0, 1, withscores: true)

      r.zadd "bar", "-inf", "s1"
      r.zadd "bar", "+inf", "s2"
      assert_equal [["s2", +Float::INFINITY], ["s1", -Float::INFINITY]], r.zrevrange("bar", 0, 1, with_scores: true)
      assert_equal [["s2", +Float::INFINITY], ["s1", -Float::INFINITY]], r.zrevrange("bar", 0, 1, withscores: true)
    end

    def test_zrangebyscore
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"
      r.zadd "foo", 4, "s4"

      assert_equal %w[s2 s3], r.zrangebyscore("foo", 2, 3)
      assert_equal [["s2", 2.0], ["s3", 3.0]], r.zrangebyscore("foo", 2, 3, with_scores: true)
      assert_equal [["s2", 2.0], ["s3", 3.0]], r.zrangebyscore("foo", 2, 3, withscores: true)

      # Exclusive ranges
      assert_equal ["s2"], r.zrangebyscore("foo", "(1", "(3")
      assert_equal ["s3"], r.zrangebyscore("foo", "(2", "(4")

      # With limit
      assert_equal %w[s2 s3], r.zrangebyscore("foo", 2, 4, limit: [0, 2])
      assert_equal ["s3"], r.zrangebyscore("foo", 2, 4, limit: [1, 1])

      # Infinity
      r.zadd "bar", "-inf", "s1"
      r.zadd "bar", "+inf", "s2"
      assert_equal(
        [["s1", -Float::INFINITY], ["s2", +Float::INFINITY]],
        r.zrangebyscore("bar", "-inf", "+inf", with_scores: true)
      )
    end

    def test_zrangebylex
      r.zadd "foo", 0, "aaa"
      r.zadd "foo", 0, "b"
      r.zadd "foo", 0, "c"
      r.zadd "foo", 0, "d"
      r.zadd "foo", 0, "e"
      r.zadd "foo", 0, "foo"
      r.zadd "foo", 0, "g"
      r.zadd "foo", 0, "zap"

      assert_equal %w[aaa b c d e foo g], r.zrangebylex("foo", "[aaa", "[g")
      assert_equal %w[b c d e foo g], r.zrangebylex("foo", "(aaa", "[g")
      assert_equal %w[b c d e foo], r.zrangebylex("foo", "(aaa", "(g")

      # With limit
      assert_equal %w[aaa b c], r.zrangebylex("foo", "[aaa", "[g", limit: [0, 3])
      assert_equal %w[c d], r.zrangebylex("foo", "[aaa", "[g", limit: [2, 2])

      # Using - and + for infinity
      assert_equal %w[aaa b c d e foo g zap], r.zrangebylex("foo", "-", "+")
    end

    def test_zrevrangebyscore
      r.zadd "foo", 1, "s1"
      r.zadd "foo", 2, "s2"
      r.zadd "foo", 3, "s3"
      r.zadd "foo", 4, "s4"

      assert_equal %w[s3 s2], r.zrevrangebyscore("foo", 3, 2)
      assert_equal [["s3", 3.0], ["s2", 2.0]], r.zrevrangebyscore("foo", 3, 2, with_scores: true)
      assert_equal [["s3", 3.0], ["s2", 2.0]], r.zrevrangebyscore("foo", 3, 2, withscores: true)

      # Exclusive ranges
      assert_equal ["s2"], r.zrevrangebyscore("foo", "(3", "(1")
      assert_equal ["s3"], r.zrevrangebyscore("foo", "(4", "(2")

      # With limit
      assert_equal %w[s4 s3], r.zrevrangebyscore("foo", 4, 2, limit: [0, 2])
      assert_equal ["s3"], r.zrevrangebyscore("foo", 4, 2, limit: [1, 1])

      # Infinity
      r.zadd "bar", "-inf", "s1"
      r.zadd "bar", "+inf", "s2"
      assert_equal(
        [["s2", +Float::INFINITY], ["s1", -Float::INFINITY]],
        r.zrevrangebyscore("bar", "+inf", "-inf", with_scores: true)
      )
    end

    def test_zrevrangebylex
      r.zadd "foo", 0, "aaa"
      r.zadd "foo", 0, "b"
      r.zadd "foo", 0, "c"
      r.zadd "foo", 0, "d"
      r.zadd "foo", 0, "e"
      r.zadd "foo", 0, "foo"
      r.zadd "foo", 0, "g"
      r.zadd "foo", 0, "zap"

      assert_equal %w[g foo e d c b aaa], r.zrevrangebylex("foo", "[g", "[aaa")
      assert_equal %w[g foo e d c b], r.zrevrangebylex("foo", "[g", "(aaa")
      assert_equal %w[foo e d c b], r.zrevrangebylex("foo", "(g", "(aaa")

      # With limit
      assert_equal %w[g foo e], r.zrevrangebylex("foo", "[g", "[aaa", limit: [0, 3])
      assert_equal %w[e d], r.zrevrangebylex("foo", "[g", "[aaa", limit: [2, 2])

      # Using - and + for infinity
      assert_equal %w[zap g foo e d c b aaa], r.zrevrangebylex("foo", "+", "-")
    end
  end
end
