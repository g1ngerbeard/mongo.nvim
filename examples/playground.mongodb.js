// Select an environment with :MongoEnv (<leader>me),
// browse collections with :MongoCollections (<leader>mc),
// and run this file or a visual selection with :MongoRun (<leader>mr).

// Optional: switch database (also used by collection autocomplete & hover)
// use("mydb")

db.users
  .find({ active: true }, { name: 1, email: 1 })
  .sort({ createdAt: -1 })
  .limit(10)
