require "uri"
require "json"
require "redis"
require "kemal-session"

module Kemal
  class Session
    # Stores each session as a Redis hash: one field for each value, named
    # "<type>:<key>", such as "int:count". Every call reads or writes Redis
    # directly. The engine keeps no session data in memory, because one engine
    # serves all requests and fibers at the same time.
    class RedisEngine < Engine
      @redis : Redis::Client
      @key_prefix : String

      def initialize(redis_url = "redis://localhost:6379/0", key_prefix = "kemal:session:")
        @redis = Redis::Client.new(URI.parse(redis_url))
        @key_prefix = key_prefix
      end

      def run_gc
        # Do Nothing. All the sessions should be set with the
        # expiration option on the keys. So long as the redis instance
        # hasn't been set up with maxmemory policy of noeviction
        # then this should be fine. `noeviction` will cause the redis
        # instance to fill up and keys will not expire from the instance
      end

      def prefix_session(session_id : String)
        "#{@key_prefix}#{session_id}"
      end

      def parse_session_id(key : String)
        key.sub(@key_prefix, "")
      end

      # A session is stored on its first write, so read-only access creates no key.
      def create_session(session_id : String)
      end

      def get_session(session_id : String) : Session?
        exists = with_hash(session_id) { |key| @redis.exists(key) }
        exists == 1 ? Kemal::Session.new(session_id) : nil
      end

      def destroy_session(session_id : String)
        @redis.del(prefix_session(session_id))
      end

      def destroy_all_sessions
        each_key { |key| @redis.del(key) }
      end

      def all_sessions : Array(Kemal::Session)
        arr = [] of Kemal::Session

        each_session do |session|
          arr << session
        end

        arr
      end

      def each_session(&)
        each_key do |key|
          yield Kemal::Session.new(parse_session_id(key))
        end
      end

      # Uses SCAN, so Redis is not blocked by a large keyspace.
      private def each_key(&)
        cursor = "0"

        loop do
          cursor, keys = @redis.scan(cursor, "#{@key_prefix}*").as(Array(Redis::Value))

          cursor = cursor.as(String)
          keys.as(Array(Redis::Value)).each { |key| yield key.to_s }

          break if cursor == "0"
        end
      end

      private def field(type : String, k : String) : String
        "#{type}:#{k}"
      end

      private def read_field(session_id : String, type : String, k : String) : String?
        with_hash(session_id) { |key| @redis.hget(key, field(type, k)) }.as(String?)
      end

      # Writes the field and renews the expiry of the session in one transaction.
      # EXEC returns the error of a command as a value, so it is raised here.
      private def write_field(session_id : String, type : String, k : String, value : String) : Nil
        with_hash(session_id) do |key|
          results = @redis.multi do |txn|
            txn.hset(key, field(type, k), value)
            txn.expire(key, Kemal::Session.config.timeout)
          end
          results.try &.each { |result| raise result if result.is_a?(Redis::Error) }
        end
      end

      # Redis deletes the hash with its last field, so an empty session leaves no key.
      private def delete_field(session_id : String, type : String, k : String) : Nil
        with_hash(session_id) { |key| @redis.hdel(key, field(type, k)) }
      end

      private def read_fields(session_id : String, type : String) : Hash(String, String)
        values = with_hash(session_id) { |key| @redis.hgetall(key) }.as(Array(Redis::Value))
        prefix = "#{type}:"
        fields = {} of String => String
        values.each_slice(2) do |(name, value)|
          name = name.as(String)
          fields[name.lchop(prefix)] = value.as(String) if name.starts_with?(prefix)
        end
        fields
      end

      # Versions up to 1.4 stored a session as one JSON string. Redis refuses
      # hash commands on such a key, so the old session is deleted and the
      # command runs again on an empty session.
      private def with_hash(session_id : String, &)
        key = prefix_session(session_id)
        begin
          yield key
        rescue ex : Redis::Error
          raise ex unless ex.message.to_s.starts_with?("WRONGTYPE")

          @redis.del(key)
          yield key
        end
      end

      macro define_delegators(vars)
        {% for name, type in vars %}
          def {{ name.id }}(session_id : String, k : String) : {{ type }}
            value = {{ name.id }}?(session_id, k)
            raise KeyError.new("Missing session key: #{k.inspect}") if value.nil?
            value
          end

          def {{ name.id }}?(session_id : String, k : String) : {{ type }}?
            read_field(session_id, {{ name.stringify }}, k).try { |value| decode_{{ name.id }}(value) }
          end

          def {{ name.id }}(session_id : String, k : String, v : {{ type }})
            write_field(session_id, {{ name.stringify }}, k, encode_{{ name.id }}(v))
          end

          def {{ name.id }}s(session_id : String) : Hash(String, {{ type }})
            read_fields(session_id, {{ name.stringify }}).transform_values { |value| decode_{{ name.id }}(value) }
          end

          def delete_{{ name.id }}(session_id : String, k : String)
            delete_field(session_id, {{ name.stringify }}, k)
          end
        {% end %}
      end

      define_delegators({
        int:    Int32,
        bigint: Int64,
        string: String,
        float:  Float64,
        bool:   Bool,
        object: Kemal::Session::StorableObject::StorableObjectContainer,
      })

      private def encode_int(value : Int32) : String
        value.to_s
      end

      private def decode_int(value : String) : Int32
        value.to_i32
      end

      private def encode_bigint(value : Int64) : String
        value.to_s
      end

      private def decode_bigint(value : String) : Int64
        value.to_i64
      end

      private def encode_string(value : String) : String
        value
      end

      private def decode_string(value : String) : String
        value
      end

      # Float64#to_s gives the shortest text that parses back to the same value.
      private def encode_float(value : Float64) : String
        value.to_s
      end

      private def decode_float(value : String) : Float64
        value.to_f64
      end

      private def encode_bool(value : Bool) : String
        value.to_s
      end

      private def decode_bool(value : String) : Bool
        value == "true"
      end

      private def encode_object(value : Kemal::Session::StorableObject::StorableObjectContainer) : String
        value.to_json
      end

      private def decode_object(value : String) : Kemal::Session::StorableObject::StorableObjectContainer
        Kemal::Session::StorableObject::StorableObjectContainer.from_json(value)
      end
    end
  end
end
