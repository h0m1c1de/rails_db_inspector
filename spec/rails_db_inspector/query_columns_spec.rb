# frozen_string_literal: true

require "spec_helper"

RSpec.describe RailsDbInspector::QueryColumns do
  let(:names) { %w[id user_id status name created_at action controller] }

  def columns(sql, table: "posts")
    described_class.new(sql, table, names)
  end

  it "reads qualified and bare columns, quoted or not" do
    expect(columns("SELECT * FROM posts WHERE user_id = 1 AND status IN ('a') ORDER BY created_at DESC LIMIT 5"))
      .to have_attributes(filters: %w[user_id status], sorts: %w[created_at])
    expect(columns('SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = $1 ORDER BY "posts"."name" ASC NULLS LAST, "posts"."id" DESC'))
      .to have_attributes(filters: %w[user_id], sorts: %w[name id])
    expect(columns("SELECT * FROM `posts` WHERE `user_id` = 1 ORDER BY `posts`.`name`"))
      .to have_attributes(filters: %w[user_id], sorts: %w[name])
  end

  it "has nothing to say about a query without conditions or order" do
    expect(columns("SELECT * FROM posts")).to have_attributes(filters: [], sorts: [])
  end

  it "ignores query log tags, even when a column has the same name as a tag" do
    tags = "/*action='show',application='Blog',controller='posts'*/"

    expect(columns("SELECT * FROM posts WHERE posts.user_id = 1 ORDER BY posts.name #{tags}"))
      .to have_attributes(filters: %w[user_id], sorts: %w[name])
    expect(columns("SELECT * FROM users WHERE users.name = 'a' ORDER BY users.id #{tags}"))
      .to have_attributes(filters: [], sorts: [])
  end

  it "is not confused by quotes in comments or comment markers in strings" do
    expect(columns("SELECT * FROM posts /* it's */ WHERE name = '/* status = 1' AND user_id = 2 -- status = 3\n ORDER BY id"))
      .to have_attributes(filters: %w[name user_id], sorts: %w[id])
  end

  it "takes no column of another table for its own" do
    joined = "SELECT * FROM posts JOIN users ON users.id = posts.user_id WHERE users.name = 'a' AND posts.status = 'b' AND action = 1"

    expect(columns("#{joined} ORDER BY users.name, posts.created_at")).to have_attributes(filters: %w[status], sorts: [])
    expect(columns("SELECT * FROM users WHERE name = 'a' ORDER BY created_at")).to have_attributes(filters: [], sorts: [])
  end

  it "stops at an order that a plain index cannot provide" do
    expect(columns("SELECT * FROM posts ORDER BY user_id, CASE WHEN status = 'open' THEN 1 ELSE 2 END, created_at").sorts).to eq %w[user_id]
    expect(columns("SELECT * FROM posts ORDER BY COALESCE(name, status), created_at").sorts).to be_empty
  end
end
