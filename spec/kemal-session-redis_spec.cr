require "./spec_helper"

describe "Kemal::Session::RedisEngine" do
  describe ".new" do
    it "can be set up with no params" do
      redis = Kemal::Session::RedisEngine.new
      redis.should_not be_nil
    end
  end

  describe ".int" do
    it "can save a value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int("int", 12)
    end

    it "can retrieve a saved value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int("int", 12)
      session.int("int").should eq 12

      REDIS.hgetall("kemal:session:#{SESSION_ID}").should eq(["int:int", "12"])
    end

    it "does not create a key on read-only access" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int?("missing").should be_nil

      value = REDIS.get("kemal:session:#{SESSION_ID}")
      value.should be_nil
    end
  end

  describe ".delete_int" do
    it "can delete a value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int("bar", 12)
      session.delete_int("bar")

      value = REDIS.get("kemal:session:#{SESSION_ID}")
      value.should be_nil
    end

    it "shouldnt raise an error on empty key" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      expect_not_raises do
        session.delete_int("bar")
      end
    end
  end

  describe ".bool" do
    it "can save a value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bool("bool", true)
    end

    it "can retrieve a saved value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bool("bool", true)
      session.bool("bool").should be_true
    end
  end

  describe ".float" do
    it "can save a value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.float("float", 3.00)
    end

    it "can retrieve a saved value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.float("float", 3.00)
      session.float("float").should eq 3.00
    end
  end

  describe ".string" do
    it "can save a value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.string("string", "kemal")
    end

    it "can retrieve a saved value" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.string("string", "kemal")
      session.string("string").should eq "kemal"
    end
  end

  describe ".object" do
    it "can be saved and retrieved" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      u = UserJsonSerializer.new(123, "charlie")
      session.object("user", u)
      new_u = session.object("user").as(UserJsonSerializer)
      new_u.id.should eq(123)
      new_u.name.should eq("charlie")
    end
  end

  describe ".destroy" do
    it "should remove session from redis" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.string("foo", "bar")
      REDIS.exists("kemal:session:#{SESSION_ID}").should eq(1)
      session.destroy
      REDIS.exists("kemal:session:#{SESSION_ID}").should eq(0)
    end
  end

  describe "#destroy" do
    it "should remove session from redis" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.string("foo", "bar")
      REDIS.exists("kemal:session:#{SESSION_ID}").should eq(1)
      Kemal::Session.destroy(SESSION_ID)
      REDIS.exists("kemal:session:#{SESSION_ID}").should eq(0)
    end

    it "should succeed if session doesnt exist in redis" do
      REDIS.exists("kemal:session:#{SESSION_ID}").should eq(0)
      expect_not_raises do
        Kemal::Session.destroy(SESSION_ID)
      end
      Kemal::Session.get(SESSION_ID).should be_nil
    end
  end

  describe "#destroy_all" do
    it "should remove all sessions in redis" do
      5.times do
        session = Kemal::Session.new(create_context(Random::Secure.hex))
        session.int("seed", 1)
      end
      arr = Kemal::Session.all
      arr.size.should eq(5)
      Kemal::Session.destroy_all
      Kemal::Session.all.size.should eq(0)
    end
  end

  describe "#get" do
    it "should return a valid Kemal::Session" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bool("flag", true)
      get_session = Kemal::Session.get(SESSION_ID)
      get_session.should_not be_nil
      if get_session
        session.id.should eq(get_session.id)
        get_session.is_a?(Kemal::Session).should be_true
      end
    end

    it "should return nil if the Kemal::Session does not exist" do
      session = Kemal::Session.get(SESSION_ID)
      session.should be_nil
    end
  end

  describe "#create" do
    it "should not persist an empty session" do
      Kemal::Session.config.engine.create_session(SESSION_ID)
      value = REDIS.get("kemal:session:#{SESSION_ID}")
      value.should be_nil
    end
  end

  describe "#all" do
    it "should return an empty array if none exist" do
      arr = Kemal::Session.all
      arr.is_a?(Array).should be_true
      arr.size.should eq(0)
    end

    it "should return an array of Kemal::Sessions" do
      3.times do
        session = Kemal::Session.new(create_context(Random::Secure.hex))
        session.int("seed", 1)
      end
      arr = Kemal::Session.all
      arr.is_a?(Array).should be_true
      arr.size.should eq(3)
    end
  end

  describe "#each" do
    it "should iterate over all sessions" do
      5.times do
        session = Kemal::Session.new(create_context(Random::Secure.hex))
        session.int("seed", 1)
      end
      count = 0
      Kemal::Session.each do |_|
        count = count + 1
      end
      count.should eq(5)
    end
  end

  describe "values" do
    it "keeps false, so a stored false is not a missing key" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bool("flag", false)
      session.bool("flag").should be_false
      session.bool?("flag").should be_false
    end

    it "raises for a missing key and returns nil with ?" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      expect_raises(KeyError) { session.int("missing") }
      session.int?("missing").should be_nil
    end

    it "keeps a float exactly and a bigint beyond Int32" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.float("pi", 0.1 + 0.2)
      session.bigint("big", Int64::MAX)
      session.float("pi").should eq(0.1 + 0.2)
      session.bigint("big").should eq(Int64::MAX)
    end

    it "lists the values of one type only" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int("a", 1)
      session.int("b:c", 2)
      session.string("a", "x")
      session.ints.should eq({"a" => 1, "b:c" => 2})
      session.strings.should eq({"a" => "x"})
    end

    it "sets the session timeout on the key" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.int("a", 1)
      ttl = REDIS.ttl("kemal:session:#{SESSION_ID}").as(Int64)
      ttl.should be > 0
      ttl.should be <= Kemal::Session.config.timeout.total_seconds
    end
  end

  describe "without a shared cache" do
    it "does not read a destroyed session" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bigint("user_id", 1_i64)
      session.bigint?("user_id").should eq(1)

      Kemal::Session.destroy(SESSION_ID)

      session.bigint?("user_id").should be_nil
    end

    it "sees a change made by another engine, such as another process" do
      session = Kemal::Session.new(create_context(SESSION_ID))
      session.bigint("user_id", 1_i64)
      session.bigint?("user_id").should eq(1)

      Kemal::Session::RedisEngine.new.bigint(SESSION_ID, "user_id", 2_i64)

      session.bigint?("user_id").should eq(2)
    end

    it "never gives one session the value of another while fibers run at the same time" do
      ids = (1..4).map { Random::Secure.hex }
      ids.each_with_index { |id, index| Kemal::Session.new(id).bigint("user_id", index.to_i64) }

      wrong = 0
      done = Channel(Nil).new
      50.times do
        spawn do
          20.times do
            index = rand(ids.size)
            wrong += 1 unless Kemal::Session.new(ids[index]).bigint?("user_id") == index
            Fiber.yield
          end
          done.send(nil)
        end
      end
      50.times { done.receive }

      wrong.should eq(0)
    end

    it "never writes one session's values into another while fibers run at the same time" do
      ids = (1..4).map { Random::Secure.hex }
      done = Channel(Nil).new
      ids.each_with_index do |id, index|
        spawn do
          20.times do |count|
            Kemal::Session.new(id).int("count:#{count}", index)
            Fiber.yield
          end
          done.send(nil)
        end
      end
      ids.size.times { done.receive }

      ids.each_with_index do |id, index|
        Kemal::Session.new(id).ints.values.uniq.should eq([index])
      end
    end
  end

  describe "a session from version 1.4 or older" do
    it "is replaced by an empty session, without an error" do
      key = "kemal:session:#{SESSION_ID}"
      REDIS.set(key, %({"int":{"old":1},"bigint":{},"string":{},"float":{},"bool":{},"object":{}}))
      session = Kemal::Session.new(create_context(SESSION_ID))

      session.int?("old").should be_nil
      REDIS.exists(key).should eq(0)

      REDIS.set(key, %({"int":{"old":1}}))
      session.int("new", 2)
      REDIS.hgetall(key).should eq(["int:new", "2"])
    end
  end
end
