-- Context-aware MongoDB (mongosh) autocomplete and hover hints for *.mongodb.js buffers.
local M = {}

local mongo = require("mongo")
local uv = vim.uv or vim.loop
local Kind = vim.lsp.protocol.CompletionItemKind
local Format = vim.lsp.protocol.InsertTextFormat

local function doc_md(entry, owner)
  local sig = entry.name .. (entry.args or "")
  if entry.ret then
    sig = sig .. " -> " .. entry.ret
  end
  local header = owner and ("`" .. owner .. "." .. sig .. "`") or ("`" .. sig .. "`")
  local lines = { header, "", entry.desc }
  if entry.example then
    table.insert(lines, "")
    table.insert(lines, "```js")
    table.insert(lines, entry.example)
    table.insert(lines, "```")
  end
  return table.concat(lines, "\n")
end

local COLLECTION_METHODS = {
  -- Read & Query
  {
    name = "find",
    args = "(filter?, projection?, options?)",
    ret = "Cursor",
    desc = "Selects documents in a collection and returns a cursor to the selected documents.",
    example = 'db.users.find({ status: "active" }, { name: 1, email: 1 }).limit(10)',
  },
  {
    name = "findOne",
    args = "(filter?, projection?, options?)",
    ret = "Document | null",
    desc = "Returns one document that satisfies the specified query criteria.",
    example = 'db.users.findOne({ _id: ObjectId("...") })',
  },
  {
    name = "findOneAndUpdate",
    args = "(filter, update, options?)",
    ret = "Document | null",
    desc = "Updates a single document based on the filter and sort criteria, returning either the original or updated document.",
    example = 'db.users.findOneAndUpdate({ _id: id }, { $set: { active: true } }, { returnDocument: "after" })',
  },
  {
    name = "findOneAndReplace",
    args = "(filter, replacement, options?)",
    ret = "Document | null",
    desc = "Replaces a single document based on the filter and sort criteria.",
    example = 'db.users.findOneAndReplace({ _id: id }, { name: "Ada", active: true }, { returnDocument: "after" })',
  },
  {
    name = "findOneAndDelete",
    args = "(filter, options?)",
    ret = "Document | null",
    desc = "Deletes a single document based on the filter and sort criteria, returning the deleted document.",
    example = "db.users.findOneAndDelete({ _id: id })",
  },
  {
    name = "aggregate",
    args = "(pipeline, options?)",
    ret = "AggregationCursor",
    desc = "Runs an aggregation pipeline on the collection and returns a cursor to the resulting documents.",
    example = 'db.orders.aggregate([{ $match: { status: "paid" } }, { $group: { _id: "$userId", total: { $sum: "$amount" } } }])',
  },
  {
    name = "countDocuments",
    args = "(filter?, options?)",
    ret = "number",
    desc = "Returns the exact count of documents matching the filter.",
    example = 'db.users.countDocuments({ active: true })',
  },
  {
    name = "estimatedDocumentCount",
    args = "(options?)",
    ret = "number",
    no_args = true,
    desc = "Returns an approximate count of all documents in the collection using collection metadata.",
    example = "db.users.estimatedDocumentCount()",
  },
  {
    name = "distinct",
    args = "(field, filter?, options?)",
    ret = "Array",
    desc = "Finds the distinct values for a specified field across a single collection.",
    example = 'db.users.distinct("role", { active: true })',
  },
  -- Write
  {
    name = "insertOne",
    args = "(document, options?)",
    ret = "InsertOneResult",
    desc = "Inserts a single document into the collection.",
    example = 'db.users.insertOne({ name: "Ada", createdAt: new Date() })',
  },
  {
    name = "insertMany",
    args = "(documents, options?)",
    ret = "InsertManyResult",
    desc = "Inserts multiple documents into the collection.",
    example = 'db.users.insertMany([{ name: "Ada" }, { name: "Grace" }], { ordered: false })',
  },
  {
    name = "updateOne",
    args = "(filter, update, options?)",
    ret = "UpdateResult",
    desc = "Updates a single document within the collection based on the filter.",
    example = 'db.users.updateOne({ _id: id }, { $set: { role: "admin" } })',
  },
  {
    name = "updateMany",
    args = "(filter, update, options?)",
    ret = "UpdateResult",
    desc = "Updates all documents that match the specified filter.",
    example = "db.users.updateMany({ active: false }, { $set: { archived: true } })",
  },
  {
    name = "replaceOne",
    args = "(filter, replacement, options?)",
    ret = "UpdateResult",
    desc = "Replaces a single document within the collection based on the filter.",
    example = 'db.users.replaceOne({ _id: id }, { name: "Ada", role: "admin" })',
  },
  {
    name = "deleteOne",
    args = "(filter, options?)",
    ret = "DeleteResult",
    desc = "Removes a single document from the collection.",
    example = "db.users.deleteOne({ _id: id })",
  },
  {
    name = "deleteMany",
    args = "(filter, options?)",
    ret = "DeleteResult",
    desc = "Removes all documents that match the filter from the collection.",
    example = 'db.logs.deleteMany({ createdAt: { $lt: ISODate("2025-01-01") } })',
  },
  {
    name = "bulkWrite",
    args = "(operations, options?)",
    ret = "BulkWriteResult",
    desc = "Performs multiple write operations (insertOne, updateOne, updateMany, replaceOne, deleteOne, deleteMany) in one batch.",
    example = 'db.users.bulkWrite([{ updateOne: { filter: { _id: id }, update: { $inc: { score: 1 } } } }])',
  },
  -- Indexes
  {
    name = "createIndex",
    args = "(keys, options?)",
    ret = "string",
    desc = "Creates an index on the collection.",
    example = "db.users.createIndex({ email: 1 }, { unique: true })",
  },
  {
    name = "createIndexes",
    args = "(keyPatterns, options?)",
    ret = "string[]",
    desc = "Creates one or more indexes on the collection.",
    example = "db.users.createIndexes([{ email: 1 }, { createdAt: -1 }])",
  },
  {
    name = "getIndexes",
    args = "()",
    ret = "IndexDescription[]",
    no_args = true,
    desc = "Returns an array of documents describing all existing indexes on the collection.",
    example = "db.users.getIndexes()",
  },
  {
    name = "dropIndex",
    args = "(index)",
    ret = "Document",
    desc = "Drops the specified index by name or key specification.",
    example = 'db.users.dropIndex("email_1")',
  },
  {
    name = "dropIndexes",
    args = "(indexes?)",
    ret = "Document",
    no_args = true,
    desc = "Drops the specified indexes or all non-_id indexes on the collection.",
    example = "db.users.dropIndexes()",
  },
  {
    name = "hideIndex",
    args = "(index)",
    ret = "Document",
    desc = "Hides an existing index from the query planner.",
    example = 'db.users.hideIndex("email_1")',
  },
  {
    name = "unhideIndex",
    args = "(index)",
    ret = "Document",
    desc = "Unhides a hidden index so the query planner can use it.",
    example = 'db.users.unhideIndex("email_1")',
  },
  {
    name = "totalIndexSize",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Reports the total size in bytes used by all indexes on the collection.",
    example = "db.users.totalIndexSize()",
  },
  -- Info, Diagnostics & Admin
  {
    name = "explain",
    args = "(verbosity?)",
    ret = "Explainable",
    desc = 'Returns query execution plan wrapper. Verbosity: "queryPlanner" | "executionStats" | "allPlansExecution".',
    example = 'db.users.explain("executionStats").find({ email: "a@b.com" })',
  },
  {
    name = "stats",
    args = "(options?)",
    ret = "Document",
    no_args = true,
    desc = "Returns storage and size statistics about the collection.",
    example = "db.users.stats()",
  },
  {
    name = "dataSize",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Returns the uncompressed size of the collection data in bytes.",
    example = "db.users.dataSize()",
  },
  {
    name = "storageSize",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Returns the total storage allocated to the collection in bytes.",
    example = "db.users.storageSize()",
  },
  {
    name = "totalSize",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Returns the total size in bytes of both collection data and indexes.",
    example = "db.users.totalSize()",
  },
  {
    name = "latencyStats",
    args = "(options?)",
    ret = "Document[]",
    no_args = true,
    desc = "Returns latency statistics for read, write, and command operations on the collection.",
    example = "db.users.latencyStats({ histograms: true })",
  },
  {
    name = "validate",
    args = "(options?)",
    ret = "Document",
    no_args = true,
    desc = "Validates the collection's data and indexes for correctness.",
    example = "db.users.validate({ full: true })",
  },
  {
    name = "drop",
    args = "()",
    ret = "boolean",
    no_args = true,
    desc = "Removes the collection and its indexes from the database.",
    example = "db.temp_users.drop()",
  },
  {
    name = "renameCollection",
    args = "(target, dropTarget?)",
    ret = "Document",
    desc = "Renames the collection within the same database.",
    example = 'db.old_users.renameCollection("users", false)',
  },
  {
    name = "watch",
    args = "(pipeline?, options?)",
    ret = "ChangeStreamCursor",
    desc = "Opens a change stream cursor to monitor real-time changes on the collection.",
    example = 'db.users.watch([{ $match: { operationType: "insert" } }])',
  },
  {
    name = "isCapped",
    args = "()",
    ret = "boolean",
    no_args = true,
    desc = "Returns true if the collection is a capped collection.",
    example = "db.logs.isCapped()",
  },
  {
    name = "getDB",
    args = "()",
    ret = "Database",
    no_args = true,
    desc = "Returns the database object for this collection.",
    example = "db.users.getDB()",
  },
  {
    name = "getFullName",
    args = "()",
    ret = "string",
    no_args = true,
    desc = "Returns the full namespace name (<db>.<collection>).",
    example = "db.users.getFullName()",
  },
  {
    name = "getName",
    args = "()",
    ret = "string",
    no_args = true,
    desc = "Returns the name of the collection.",
    example = "db.users.getName()",
  },
  {
    name = "getPlanCache",
    args = "()",
    ret = "PlanCache",
    no_args = true,
    desc = "Returns an interface to view and clear the query plan cache for this collection.",
    example = "db.users.getPlanCache().list()",
  },
}

local CURSOR_METHODS = {
  {
    name = "toArray",
    args = "()",
    ret = "Document[]",
    no_args = true,
    desc = "Iterates the cursor and returns all remaining documents in an array.",
    example = "db.users.find({ active: true }).toArray()",
  },
  {
    name = "forEach",
    args = "(callback)",
    ret = "void",
    desc = "Iterates the cursor and applies a JavaScript function to each document.",
    example = "db.users.find().forEach(doc => print(doc.email))",
  },
  {
    name = "map",
    args = "(callback)",
    ret = "Array",
    desc = "Applies a function to each document visited by the cursor and collects the return values in an array.",
    example = "db.users.find().map(doc => doc._id)",
  },
  {
    name = "sort",
    args = "(sortSpec)",
    ret = "Cursor",
    desc = "Specifies the order in which the query returns matching documents (1 ascending, -1 descending).",
    example = "db.users.find().sort({ createdAt: -1 })",
  },
  {
    name = "limit",
    args = "(n)",
    ret = "Cursor",
    desc = "Constrains the maximum number of documents returned by the cursor.",
    example = "db.users.find().limit(20)",
  },
  {
    name = "skip",
    args = "(n)",
    ret = "Cursor",
    desc = "Controls where MongoDB begins returning results by skipping the first n documents.",
    example = "db.users.find().skip(20).limit(20)",
  },
  {
    name = "project",
    args = "(projection)",
    ret = "Cursor",
    desc = "Sets the projection specification to include (1) or exclude (0) fields.",
    example = "db.users.find().project({ name: 1, _id: 0 })",
  },
  {
    name = "next",
    args = "()",
    ret = "Document | null",
    no_args = true,
    desc = "Returns the next document in the cursor.",
    example = "const doc = cursor.next()",
  },
  {
    name = "tryNext",
    args = "()",
    ret = "Document | null",
    no_args = true,
    desc = "Returns the next document if available without blocking (useful for tailable/change stream cursors).",
    example = "const doc = cursor.tryNext()",
  },
  {
    name = "hasNext",
    args = "()",
    ret = "boolean",
    no_args = true,
    desc = "Returns true if the cursor has more documents to iterate.",
    example = "while (cursor.hasNext()) { printjson(cursor.next()) }",
  },
  {
    name = "explain",
    args = "(verbosity?)",
    ret = "Document",
    no_args = true,
    desc = 'Returns the query execution plan for the cursor. Verbosity: "queryPlanner" | "executionStats" | "allPlansExecution".',
    example = 'db.users.find({ active: true }).explain("executionStats")',
  },
  {
    name = "hint",
    args = "(index)",
    ret = "Cursor",
    desc = "Forces the query optimizer to use a specific index (name or key spec).",
    example = "db.users.find({ email: /@acme/ }).hint({ email: 1 })",
  },
  {
    name = "batchSize",
    args = "(size)",
    ret = "Cursor",
    desc = "Specifies the number of documents to return in each batch of the response.",
    example = "db.users.find().batchSize(500)",
  },
  {
    name = "maxTimeMS",
    args = "(ms)",
    ret = "Cursor",
    desc = "Specifies a cumulative time limit in milliseconds for processing operations on the cursor.",
    example = "db.users.find({ tags: 'a' }).maxTimeMS(5000)",
  },
  {
    name = "collation",
    args = "(collationSpec)",
    ret = "Cursor",
    desc = "Specifies language-specific rules for string comparison (case sensitivity, accents, etc.).",
    example = 'db.users.find({ name: "ada" }).collation({ locale: "en", strength: 2 })',
  },
  {
    name = "comment",
    args = "(comment)",
    ret = "Cursor",
    desc = "Attaches a comment to the query for easier tracing in database profiler and logs.",
    example = 'db.users.find().comment("debug-active-users")',
  },
  {
    name = "allowDiskUse",
    args = "(allow?)",
    ret = "Cursor",
    no_args = true,
    desc = "Allows writing temporary files to disk when sorting exceeds memory limits.",
    example = "db.users.find().sort({ bio: 1 }).allowDiskUse()",
  },
  {
    name = "readPref",
    args = "(mode, tagSet?)",
    ret = "Cursor",
    desc = 'Controls how the client routes reads in a replica set ("primary", "secondary", "secondaryPreferred", "nearest").',
    example = 'db.users.find().readPref("secondaryPreferred")',
  },
  {
    name = "readConcern",
    args = "(level)",
    ret = "Cursor",
    desc = 'Specifies the read concern level ("local", "available", "majority", "linearizable", "snapshot").',
    example = 'db.users.find().readConcern("majority")',
  },
  {
    name = "count",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Counts the number of documents referenced by the cursor (prefer countDocuments() for new code).",
    example = "db.users.find({ active: true }).count()",
  },
  {
    name = "itcount",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Exhausts the cursor and counts the number of documents returned.",
    example = "db.users.find({ active: true }).itcount()",
  },
  {
    name = "close",
    args = "()",
    ret = "void",
    no_args = true,
    desc = "Closes the cursor and frees associated server resources.",
    example = "cursor.close()",
  },
  {
    name = "isClosed",
    args = "()",
    ret = "boolean",
    no_args = true,
    desc = "Returns true if the cursor is closed.",
    example = "cursor.isClosed()",
  },
  {
    name = "objsLeftInBatch",
    args = "()",
    ret = "number",
    no_args = true,
    desc = "Returns the number of documents remaining in the current cursor batch.",
    example = "cursor.objsLeftInBatch()",
  },
  {
    name = "noCursorTimeout",
    args = "()",
    ret = "Cursor",
    no_args = true,
    desc = "Prevents the server from automatically closing an idle cursor after inactivity.",
    example = "db.users.find().noCursorTimeout()",
  },
  {
    name = "pretty",
    args = "()",
    ret = "Cursor",
    no_args = true,
    desc = "Configures cursor results to be displayed in an easy-to-read format (no-op in mongosh, kept for compat).",
    example = "db.users.find().pretty()",
  },
  {
    name = "max",
    args = "(indexBounds)",
    ret = "Cursor",
    desc = "Specifies the exclusive upper bound for a specific index.",
    example = "db.users.find().hint({ age: 1 }).max({ age: 30 })",
  },
  {
    name = "min",
    args = "(indexBounds)",
    ret = "Cursor",
    desc = "Specifies the inclusive lower bound for a specific index.",
    example = "db.users.find().hint({ age: 1 }).min({ age: 18 })",
  },
  {
    name = "returnKey",
    args = "(enabled?)",
    ret = "Cursor",
    no_args = true,
    desc = "Modifies the cursor to return only the index keys.",
    example = "db.users.find().returnKey()",
  },
  {
    name = "showRecordId",
    args = "()",
    ret = "Cursor",
    no_args = true,
    desc = "Adds an internal $recordId field to each returned document.",
    example = "db.users.find().showRecordId()",
  },
  {
    name = "tailable",
    args = "(opts?)",
    ret = "Cursor",
    no_args = true,
    desc = "Marks the cursor as tailable (for capped collections).",
    example = "db.oplog.find().tailable()",
  },
}

local DB_METHODS = {
  {
    name = "getCollection",
    args = "(name)",
    ret = "Collection",
    desc = "Returns a collection or view object by name (useful for names with hyphens or dots).",
    example = 'db.getCollection("user-events").find().limit(5)',
  },
  {
    name = "getCollectionNames",
    args = "()",
    ret = "string[]",
    no_args = true,
    desc = "Returns an array containing the names of all collections and views in the current database.",
    example = "db.getCollectionNames()",
  },
  {
    name = "getCollectionInfos",
    args = "(filter?, nameOnly?)",
    ret = "Document[]",
    no_args = true,
    desc = "Returns an array of documents with metadata and options for collections and views.",
    example = "db.getCollectionInfos()",
  },
  {
    name = "createCollection",
    args = "(name, options?)",
    ret = "Document",
    desc = "Explicitly creates a new collection or view with optional validation, capped, or timeseries settings.",
    example = 'db.createCollection("events", { timeseries: { timeField: "ts" } })',
  },
  {
    name = "createView",
    args = "(view, source, pipeline, options?)",
    ret = "Document",
    desc = "Creates a read-only view by applying an aggregation pipeline to a source collection or view.",
    example = 'db.createView("activeUsers", "users", [{ $match: { active: true } }])',
  },
  {
    name = "getSiblingDB",
    args = "(name)",
    ret = "Database",
    desc = "Returns another database without switching the current db variable.",
    example = 'db.getSiblingDB("analytics").events.countDocuments()',
  },
  {
    name = "getName",
    args = "()",
    ret = "string",
    no_args = true,
    desc = "Returns the name of the current database.",
    example = "db.getName()",
  },
  {
    name = "runCommand",
    args = "(command)",
    ret = "Document",
    desc = "Runs a database command against the current database.",
    example = "db.runCommand({ ping: 1 })",
  },
  {
    name = "adminCommand",
    args = "(command)",
    ret = "Document",
    desc = "Runs a database command against the admin database.",
    example = "db.adminCommand({ listDatabases: 1 })",
  },
  {
    name = "aggregate",
    args = "(pipeline, options?)",
    ret = "AggregationCursor",
    desc = "Runs a database-level / admin aggregation pipeline (e.g. $currentOp, $listLocalSessions, $documents).",
    example = "db.aggregate([{ $currentOp: {} }])",
  },
  {
    name = "stats",
    args = "(scale?)",
    ret = "Document",
    no_args = true,
    desc = "Returns storage statistics reflecting the current database's state.",
    example = "db.stats()",
  },
  {
    name = "dropDatabase",
    args = "(writeConcern?)",
    ret = "Document",
    no_args = true,
    desc = "Removes the current database and deletes all associated data files.",
    example = "db.dropDatabase()",
  },
  {
    name = "currentOp",
    args = "(filter?)",
    ret = "Document",
    no_args = true,
    desc = "Returns information on in-progress operations on the database instance.",
    example = "db.currentOp({ active: true, secs_running: { $gt: 3 } })",
  },
  {
    name = "killOp",
    args = "(opid)",
    ret = "Document",
    desc = "Terminates an operation specified by its operation ID.",
    example = "db.killOp(12345)",
  },
  {
    name = "serverStatus",
    args = "(options?)",
    ret = "Document",
    no_args = true,
    desc = "Returns a document providing an overview of the database process's state and metrics.",
    example = "db.serverStatus()",
  },
  {
    name = "version",
    args = "()",
    ret = "string",
    no_args = true,
    desc = "Returns the version of the mongod or mongos instance.",
    example = "db.version()",
  },
  {
    name = "hello",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns a document describing the role and topology of the mongod instance.",
    example = "db.hello()",
  },
  {
    name = "listCommands",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Lists all available database commands.",
    example = "db.listCommands()",
  },
  {
    name = "watch",
    args = "(pipeline?, options?)",
    ret = "ChangeStreamCursor",
    desc = "Opens a change stream cursor for all non-system collections in the current database.",
    example = "db.watch()",
  },
  {
    name = "getMongo",
    args = "()",
    ret = "Mongo",
    no_args = true,
    desc = "Returns the current Mongo connection object.",
    example = "db.getMongo().getDBNames()",
  },
  {
    name = "getProfilingStatus",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns the current database profiler level and slowms threshold.",
    example = "db.getProfilingStatus()",
  },
  {
    name = "setProfilingLevel",
    args = "(level, options?)",
    ret = "Document",
    desc = "Modifies the database profiler level (0 = off, 1 = slow ops, 2 = all ops).",
    example = "db.setProfilingLevel(1, { slowms: 100 })",
  },
  {
    name = "fsyncLock",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Flushes writes to disk and locks the database to prevent further writes.",
    example = "db.fsyncLock()",
  },
  {
    name = "fsyncUnlock",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Unlocks a database locked with db.fsyncLock().",
    example = "db.fsyncUnlock()",
  },
  {
    name = "printCollectionStats",
    args = "(scale?)",
    ret = "void",
    no_args = true,
    desc = "Prints statistics for every collection in the current database.",
    example = "db.printCollectionStats()",
  },
  {
    name = "printReplicationInfo",
    args = "()",
    ret = "void",
    no_args = true,
    desc = "Prints a formatted report of the replica set oplog status.",
    example = "db.printReplicationInfo()",
  },
  {
    name = "printShardingStatus",
    args = "(verbose?)",
    ret = "void",
    no_args = true,
    desc = "Prints a formatted report of the sharding configuration and chunks.",
    example = "db.printShardingStatus()",
  },
  {
    name = "getUser",
    args = "(username, args?)",
    ret = "Document | null",
    desc = "Returns user information for a specified user on the current database.",
    example = 'db.getUser("appUser")',
  },
  {
    name = "getUsers",
    args = "(args?)",
    ret = "Document[]",
    no_args = true,
    desc = "Returns information for all users associated with the current database.",
    example = "db.getUsers()",
  },
  {
    name = "createUser",
    args = "(user, writeConcern?)",
    ret = "Document",
    desc = "Creates a new user for the current database.",
    example = 'db.createUser({ user: "reader", pwd: "...", roles: ["read"] })',
  },
  {
    name = "dropUser",
    args = "(username, writeConcern?)",
    ret = "Document",
    desc = "Removes the specified user from the current database.",
    example = 'db.dropUser("reader")',
  },
  {
    name = "grantRolesToUser",
    args = "(username, roles, writeConcern?)",
    ret = "Document",
    desc = "Grants additional roles to an existing user.",
    example = 'db.grantRolesToUser("appUser", ["readWrite"])',
  },
  {
    name = "revokeRolesFromUser",
    args = "(username, roles, writeConcern?)",
    ret = "Document",
    desc = "Removes one or more roles from a user on the current database.",
    example = 'db.revokeRolesFromUser("appUser", ["readWrite"])',
  },
  {
    name = "getRole",
    args = "(rolename, args?)",
    ret = "Document | null",
    desc = "Returns inheritance and privilege information for a user-defined role.",
    example = 'db.getRole("customRole", { showPrivileges: true })',
  },
  {
    name = "getRoles",
    args = "(args?)",
    ret = "Document[]",
    no_args = true,
    desc = "Returns information for all user-defined roles in the database.",
    example = "db.getRoles({ showBuiltinRoles: true })",
  },
}

local MONGO_METHODS = {
  {
    name = "getDB",
    args = "(name)",
    ret = "Database",
    desc = "Returns a database object from this Mongo connection.",
    example = 'db.getMongo().getDB("mydb")',
  },
  {
    name = "getDBNames",
    args = "()",
    ret = "string[]",
    no_args = true,
    desc = "Returns an array of all database names on the server.",
    example = "db.getMongo().getDBNames()",
  },
  {
    name = "getReadPrefMode",
    args = "()",
    ret = "string",
    no_args = true,
    desc = "Returns the current read preference mode for the connection.",
    example = "db.getMongo().getReadPrefMode()",
  },
  {
    name = "setReadPref",
    args = "(mode, tagSet?, hedgeOptions?)",
    ret = "void",
    desc = "Sets the read preference for the current connection.",
    example = 'db.getMongo().setReadPref("secondaryPreferred")',
  },
  {
    name = "startSession",
    args = "(options?)",
    ret = "Session",
    no_args = true,
    desc = "Starts a logical session for causal consistency or multi-document transactions.",
    example = "const session = db.getMongo().startSession()",
  },
  {
    name = "watch",
    args = "(pipeline?, options?)",
    ret = "ChangeStreamCursor",
    desc = "Opens a change stream cursor for all non-system collections across all databases.",
    example = "db.getMongo().watch()",
  },
  {
    name = "close",
    args = "()",
    ret = "void",
    no_args = true,
    desc = "Closes the Mongo connection.",
    example = "conn.close()",
  },
}

local RS_METHODS = {
  {
    name = "status",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns the replica set status from the point of view of the connected member.",
    example = "rs.status()",
  },
  {
    name = "conf",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns the current replica set configuration document.",
    example = "rs.conf()",
  },
  {
    name = "hello",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns replica set topology and role info for the current node.",
    example = "rs.hello()",
  },
  {
    name = "initiate",
    args = "(config?)",
    ret = "Document",
    desc = "Initializes a new replica set.",
    example = "rs.initiate()",
  },
  {
    name = "reconfig",
    args = "(config, options?)",
    ret = "Document",
    desc = "Applies a new configuration document to an existing replica set.",
    example = "rs.reconfig(cfg)",
  },
  {
    name = "add",
    args = "(hostCfg)",
    ret = "Document",
    desc = "Adds a member to the replica set.",
    example = 'rs.add("mongo4:27017")',
  },
  {
    name = "remove",
    args = "(hostname)",
    ret = "Document",
    desc = "Removes a member from the replica set.",
    example = 'rs.remove("mongo4:27017")',
  },
  {
    name = "stepDown",
    args = "(stepDownSecs?, secondaryCatchUpPeriodSecs?)",
    ret = "Document",
    desc = "Forces the replica set primary to become a secondary.",
    example = "rs.stepDown(60)",
  },
  {
    name = "printReplicationInfo",
    args = "()",
    ret = "void",
    no_args = true,
    desc = "Prints a formatted report of the replica set oplog size and time range.",
    example = "rs.printReplicationInfo()",
  },
  {
    name = "printSecondaryReplicationInfo",
    args = "()",
    ret = "void",
    no_args = true,
    desc = "Prints replication lag for each secondary member.",
    example = "rs.printSecondaryReplicationInfo()",
  },
}

local SH_METHODS = {
  {
    name = "status",
    args = "(verbose?)",
    ret = "void",
    no_args = true,
    desc = "Prints a formatted report of the sharding configuration and chunk distribution.",
    example = "sh.status()",
  },
  {
    name = "enableSharding",
    args = "(database, primaryShard?)",
    ret = "Document",
    desc = "Enables sharding on the specified database.",
    example = 'sh.enableSharding("mydb")',
  },
  {
    name = "shardCollection",
    args = "(namespace, key, unique?, options?)",
    ret = "Document",
    desc = "Shards a collection using the specified shard key.",
    example = 'sh.shardCollection("mydb.events", { tenantId: 1, _id: 1 })',
  },
  {
    name = "getBalancerState",
    args = "()",
    ret = "boolean",
    no_args = true,
    desc = "Returns true if the sharded cluster balancer is enabled.",
    example = "sh.getBalancerState()",
  },
  {
    name = "isBalancerRunning",
    args = "()",
    ret = "Document",
    no_args = true,
    desc = "Returns whether the balancer is currently executing a migration round.",
    example = "sh.isBalancerRunning()",
  },
  {
    name = "startBalancer",
    args = "(timeout?, interval?)",
    ret = "Document",
    no_args = true,
    desc = "Starts the balancer thread in a sharded cluster.",
    example = "sh.startBalancer()",
  },
  {
    name = "stopBalancer",
    args = "(timeout?, interval?)",
    ret = "Document",
    no_args = true,
    desc = "Disables the balancer in a sharded cluster.",
    example = "sh.stopBalancer()",
  },
}

local EJSON_METHODS = {
  {
    name = "stringify",
    args = "(value, replacer?, space?, options?)",
    ret = "string",
    desc = "Serializes a BSON/JS value to an Extended JSON string.",
    example = "print(EJSON.stringify(doc, null, 2, { relaxed: true }))",
  },
  {
    name = "parse",
    args = "(text, options?)",
    ret = "any",
    desc = "Parses an Extended JSON string into BSON/JS objects.",
    example = 'EJSON.parse(\'{"_id":{"$oid":"..."}}\')',
  },
  {
    name = "serialize",
    args = "(doc, options?)",
    ret = "Object",
    desc = "Converts a BSON object into a plain Extended JSON object.",
    example = "EJSON.serialize(doc)",
  },
  {
    name = "deserialize",
    args = "(ejson, options?)",
    ret = "Object",
    desc = "Converts a plain Extended JSON object back into BSON types.",
    example = "EJSON.deserialize(raw)",
  },
}

local GLOBALS = {
  -- Shell globals & helpers
  {
    name = "db",
    kind = Kind.Variable,
    ret = "Database",
    desc = "Current database handle in mongosh.",
    example = "db.users.find().limit(5)",
  },
  {
    name = "use",
    kind = Kind.Function,
    args = "(dbName)",
    ret = "void",
    desc = "Switches the active database for the current mongosh session.",
    example = 'use("my_database")',
  },
  {
    name = "load",
    kind = Kind.Function,
    args = "(filePath)",
    ret = "boolean",
    desc = "Loads and executes a JavaScript file relative to the workspace root.",
    example = 'load("lib/helpers.js")',
  },
  {
    name = "print",
    kind = Kind.Function,
    args = "(...args)",
    ret = "void",
    desc = "Prints values to stdout.",
    example = 'print("count:", count)',
  },
  {
    name = "printjson",
    kind = Kind.Function,
    args = "(value)",
    ret = "void",
    desc = "Prints a document formatted as JSON/mongosh output.",
    example = "printjson(db.users.findOne())",
  },
  {
    name = "sleep",
    kind = Kind.Function,
    args = "(ms)",
    ret = "void",
    desc = "Suspends execution for the specified number of milliseconds.",
    example = "sleep(1000)",
  },
  {
    name = "show",
    kind = Kind.Function,
    args = "(target)",
    ret = "void",
    desc = 'Displays shell info: "dbs", "collections", "users", "roles", "profile", "logs".',
    example = 'show("collections")',
  },
  {
    name = "rs",
    kind = Kind.Module,
    ret = "ReplicaSet",
    desc = "Replica set helper object (rs.status(), rs.conf(), ...).",
    example = "rs.status()",
  },
  {
    name = "sh",
    kind = Kind.Module,
    ret = "Sharding",
    desc = "Sharded cluster helper object (sh.status(), sh.shardCollection(), ...).",
    example = "sh.status()",
  },
  {
    name = "EJSON",
    kind = Kind.Module,
    ret = "EJSON",
    desc = "Extended JSON serialization/deserialization helper.",
    example = "EJSON.stringify(doc, null, 2)",
  },
  {
    name = "Mongo",
    kind = Kind.Constructor,
    args = "(uri?, options?)",
    ret = "Mongo",
    desc = "Creates a new connection to a MongoDB deployment.",
    example = 'const conn = new Mongo("mongodb://localhost:27017")',
  },
  {
    name = "connect",
    kind = Kind.Function,
    args = "(uri, user?, password?)",
    ret = "Database",
    desc = "Connects to a MongoDB instance and returns the database handle.",
    example = 'const otherDb = connect("mongodb://localhost:27017/mydb")',
  },
  -- BSON constructors
  {
    name = "ObjectId",
    kind = Kind.Constructor,
    args = "(hex?)",
    ret = "ObjectId",
    desc = "Creates a BSON ObjectId (generates a new one if no 24-char hex string is provided).",
    example = 'ObjectId("65f1a2b3c4d5e6f7a8b9c0d1")',
  },
  {
    name = "ISODate",
    kind = Kind.Constructor,
    args = "(isoString?)",
    ret = "Date",
    desc = "Creates a BSON Date from an ISO-8601 date string (defaults to current time).",
    example = 'ISODate("2026-01-01T00:00:00Z")',
  },
  {
    name = "NumberInt",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Int32",
    desc = "Creates a 32-bit BSON integer.",
    example = "NumberInt(42)",
  },
  {
    name = "NumberLong",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Long",
    desc = "Creates a 64-bit BSON integer.",
    example = 'NumberLong("9007199254740993")',
  },
  {
    name = "NumberDecimal",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Decimal128",
    desc = "Creates a high-precision 128-bit BSON decimal.",
    example = 'NumberDecimal("19.99")',
  },
  {
    name = "Int32",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Int32",
    desc = "Creates a 32-bit BSON integer.",
    example = "Int32(42)",
  },
  {
    name = "Long",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Long",
    desc = "Creates a 64-bit BSON integer.",
    example = 'Long("12345678901234")',
  },
  {
    name = "Double",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Double",
    desc = "Creates a 64-bit floating point BSON Double.",
    example = "Double(3.14)",
  },
  {
    name = "Decimal128",
    kind = Kind.Constructor,
    args = "(value)",
    ret = "Decimal128",
    desc = "Creates a 128-bit BSON Decimal128.",
    example = 'Decimal128("19.99")',
  },
  {
    name = "UUID",
    kind = Kind.Constructor,
    args = "(hex?)",
    ret = "UUID",
    desc = "Creates a BSON Binary subtype 4 UUID (generates a random UUID v4 if omitted).",
    example = 'UUID("550e8400-e29b-41d4-a716-446655440000")',
  },
  {
    name = "Timestamp",
    kind = Kind.Constructor,
    args = "({ t, i })",
    ret = "Timestamp",
    desc = "Creates a BSON Timestamp (seconds since epoch `t` and ordinal `i`).",
    example = "Timestamp({ t: 1700000000, i: 1 })",
  },
  {
    name = "BinData",
    kind = Kind.Constructor,
    args = "(subtype, base64)",
    ret = "Binary",
    desc = "Creates a BSON Binary value from a subtype and base64 string.",
    example = 'BinData(0, "SGVsbG8=")',
  },
  {
    name = "DBRef",
    kind = Kind.Constructor,
    args = "(collection, id, db?)",
    ret = "DBRef",
    desc = "Creates a BSON DBRef referencing a document in another collection.",
    example = 'DBRef("users", ObjectId("..."))',
  },
  {
    name = "MinKey",
    kind = Kind.Constructor,
    args = "()",
    ret = "MinKey",
    no_args = true,
    desc = "BSON type that compares less than all other possible BSON element values.",
    example = "MinKey()",
  },
  {
    name = "MaxKey",
    kind = Kind.Constructor,
    args = "()",
    ret = "MaxKey",
    no_args = true,
    desc = "BSON type that compares greater than all other possible BSON element values.",
    example = "MaxKey()",
  },
}

local OPERATORS = {
  -- Aggregation pipeline stages
  { name = "$match", ret = "stage", desc = "Filters documents to pass only those matching the condition.", example = '{ $match: { status: "active" } }' },
  { name = "$group", ret = "stage", desc = "Groups input documents by _id expression and applies accumulators.", example = '{ $group: { _id: "$category", total: { $sum: "$price" } } }' },
  { name = "$project", ret = "stage", desc = "Reshapes each document, including, excluding, or computing fields.", example = '{ $project: { name: 1, fullName: { $concat: ["$first", " ", "$last"] } } }' },
  { name = "$sort", ret = "stage", desc = "Sorts all input documents by the specified sort key (1 asc, -1 desc).", example = "{ $sort: { createdAt: -1 } }" },
  { name = "$limit", ret = "stage", desc = "Limits the number of documents passed to the next stage.", example = "{ $limit: 10 }" },
  { name = "$skip", ret = "stage", desc = "Skips the first n documents and passes the remaining documents.", example = "{ $skip: 20 }" },
  { name = "$unwind", ret = "stage", desc = "Deconstructs an array field into one document per array element.", example = '{ $unwind: { path: "$items", preserveNullAndEmptyArrays: true } }' },
  { name = "$lookup", ret = "stage", desc = "Performs a left outer join to another collection in the same database.", example = '{ $lookup: { from: "orders", localField: "_id", foreignField: "userId", as: "orders" } }' },
  { name = "$addFields", ret = "stage", desc = "Adds new fields or overwrites existing fields on documents.", example = '{ $addFields: { total: { $multiply: ["$qty", "$price"] } } }' },
  { name = "$count", ret = "stage", desc = "Passes a single document containing the count of documents at this stage.", example = '{ $count: "totalUsers" }' },
  { name = "$facet", ret = "stage", desc = "Processes multiple aggregation pipelines within a single stage on the same input.", example = '{ $facet: { data: [{ $limit: 10 }], total: [{ $count: "count" }] } }' },
  { name = "$bucket", ret = "stage", desc = "Categorizes documents into groups (buckets) based on explicit boundaries.", example = '{ $bucket: { groupBy: "$age", boundaries: [0, 18, 65], default: "65+" } }' },
  { name = "$bucketAuto", ret = "stage", desc = "Categorizes documents into a specified number of evenly distributed buckets.", example = '{ $bucketAuto: { groupBy: "$price", buckets: 5 } }' },
  { name = "$replaceRoot", ret = "stage", desc = "Replaces the input document with the specified embedded document.", example = '{ $replaceRoot: { newRoot: "$profile" } }' },
  { name = "$replaceWith", ret = "stage", desc = "Shorthand for $replaceRoot; replaces the input document with an expression.", example = '{ $replaceWith: "$profile" }' },
  { name = "$sample", ret = "stage", desc = "Randomly selects the specified number of documents from its input.", example = "{ $sample: { size: 5 } }" },
  { name = "$sortByCount", ret = "stage", desc = "Groups by an expression and sorts by count descending.", example = '{ $sortByCount: "$status" }' },
  { name = "$graphLookup", ret = "stage", desc = "Performs a recursive search on a collection.", example = '{ $graphLookup: { from: "employees", startWith: "$managerId", connectFromField: "managerId", connectToField: "_id", as: "chain" } }' },
  { name = "$unionWith", ret = "stage", desc = "Performs a union of two collections' pipelines.", example = '{ $unionWith: { coll: "archive_orders", pipeline: [{ $match: { year: 2025 } }] } }' },
  { name = "$out", ret = "stage", desc = "Writes the resulting documents of the pipeline to a collection (replaces it).", example = '{ $out: "summary_collection" }' },
  { name = "$merge", ret = "stage", desc = "Writes the results of the pipeline to a specified collection, merging into existing docs.", example = '{ $merge: { into: "summary", on: "_id", whenMatched: "replace" } }' },
  { name = "$redact", ret = "stage", desc = "Restricts document contents based on information stored in the documents themselves.", example = '{ $redact: { $cond: [{ $eq: ["$level", 1] }, "$$DESCEND", "$$PRUNE"] } }' },
  { name = "$geoNear", ret = "stage", desc = "Outputs documents in order of nearest to farthest from a specified point.", example = '{ $geoNear: { near: { type: "Point", coordinates: [0, 0] }, distanceField: "dist" } }' },
  { name = "$setWindowFields", ret = "stage", desc = "Performs window function calculations over partitions of documents.", example = '{ $setWindowFields: { partitionBy: "$team", sortBy: { ts: 1 }, output: { runningTotal: { $sum: "$val", window: { documents: ["unbounded", "current"] } } } } }' },
  { name = "$documents", ret = "stage", desc = "Returns literal documents from input expressions.", example = "{ $documents: [{ x: 1 }, { x: 2 }] }" },
  { name = "$densify", ret = "stage", desc = "Creates new documents in a sequence where values are missing.", example = '{ $densify: { field: "ts", range: { step: 1, unit: "hour", bounds: "full" } } }' },
  { name = "$fill", ret = "stage", desc = "Populates null and missing field values within documents.", example = '{ $fill: { sortBy: { ts: 1 }, output: { score: { method: "linear" } } } }' },

  -- Query & comparison operators
  { name = "$eq", ret = "query", desc = "Matches values that are equal to a specified value.", example = '{ status: { $eq: "active" } }' },
  { name = "$ne", ret = "query", desc = "Matches all values that are not equal to a specified value.", example = '{ status: { $ne: "deleted" } }' },
  { name = "$gt", ret = "query", desc = "Matches values that are greater than a specified value.", example = "{ age: { $gt: 18 } }" },
  { name = "$gte", ret = "query", desc = "Matches values that are greater than or equal to a specified value.", example = '{ createdAt: { $gte: ISODate("2026-01-01") } }' },
  { name = "$lt", ret = "query", desc = "Matches values that are less than a specified value.", example = "{ price: { $lt: 100 } }" },
  { name = "$lte", ret = "query", desc = "Matches values that are less than or equal to a specified value.", example = "{ price: { $lte: 100 } }" },
  { name = "$in", ret = "query/expr", desc = "Matches any of the values specified in an array (or checks membership in aggregation).", example = '{ status: { $in: ["active", "pending"] } }' },
  { name = "$nin", ret = "query", desc = "Matches none of the values specified in an array.", example = '{ role: { $nin: ["guest", "banned"] } }' },
  { name = "$and", ret = "query/expr", desc = "Joins clauses with a logical AND.", example = "{ $and: [{ active: true }, { age: { $gte: 18 } }] }" },
  { name = "$or", ret = "query/expr", desc = "Joins clauses with a logical OR.", example = '{ $or: [{ role: "admin" }, { active: true }] }' },
  { name = "$nor", ret = "query", desc = "Joins query clauses with a logical NOR (fails all clauses).", example = '{ $nor: [{ deleted: true }, { banned: true }] }' },
  { name = "$not", ret = "query/expr", desc = "Inverts the effect of a query/aggregation expression.", example = "{ price: { $not: { $gt: 100 } } }" },
  { name = "$exists", ret = "query", desc = "Matches documents that have (or do not have) the specified field.", example = "{ deletedAt: { $exists: false } }" },
  { name = "$type", ret = "query/expr", desc = "Selects documents where field is of specified BSON type, or returns BSON type in aggregation.", example = '{ score: { $type: "number" } }' },
  { name = "$expr", ret = "query", desc = "Allows use of aggregation expressions within a find() query.", example = '{ $expr: { $gt: ["$spent", "$budget"] } }' },
  { name = "$regex", ret = "query", desc = "Selects documents where values match a specified regular expression.", example = '{ email: { $regex: "@acme\\\\.com$", $options: "i" } }' },
  { name = "$options", ret = "query", desc = "Regex option flags used alongside $regex (i, m, x, s).", example = '{ name: { $regex: "^ada", $options: "i" } }' },
  { name = "$text", ret = "query", desc = "Performs a text search on fields indexed with a text index.", example = '{ $text: { $search: "mongodb atlas" } }' },
  { name = "$search", ret = "query/stage", desc = "Text search string inside $text, or Atlas Search pipeline stage.", example = '{ $text: { $search: "coffee" } }' },
  { name = "$all", ret = "query", desc = "Matches arrays that contain all elements specified in the query.", example = '{ tags: { $all: ["go", "mongo"] } }' },
  { name = "$elemMatch", ret = "query", desc = "Matches documents containing an array element that matches all specified criteria.", example = '{ items: { $elemMatch: { sku: "A1", qty: { $gt: 2 } } } }' },
  { name = "$size", ret = "query/expr", desc = "Matches arrays of a given length (query) or returns array length (aggregation).", example = "{ tags: { $size: 3 } }" },
  { name = "$mod", ret = "query", desc = "Performs a modulo operation on the value of a field.", example = "{ qty: { $mod: [4, 0] } }" },
  { name = "$slice", ret = "proj/expr", desc = "Returns a subset of an array in projection or aggregation.", example = "{ comments: { $slice: 5 } }" },
  { name = "$jsonSchema", ret = "query", desc = "Validates documents against the given JSON Schema.", example = '{ $jsonSchema: { required: ["name", "email"] } }' },

  -- Update operators (and shared stage/update operators)
  { name = "$set", ret = "update/stage", desc = "Sets field values in an update, or adds/overwrites fields in an aggregation pipeline.", example = '{ $set: { updatedAt: new Date() } }' },
  { name = "$unset", ret = "update/stage", desc = "Removes specified fields in an update or aggregation pipeline.", example = '{ $unset: { tempField: "" } }' },
  { name = "$setOnInsert", ret = "update", desc = "Sets field values only if an upsert operation inserts a new document.", example = "{ $setOnInsert: { createdAt: new Date() } }" },
  { name = "$inc", ret = "update", desc = "Increments the value of a field by the specified amount.", example = "{ $inc: { views: 1 } }" },
  { name = "$mul", ret = "update", desc = "Multiplies the value of a field by the specified amount.", example = "{ $mul: { price: 1.1 } }" },
  { name = "$min", ret = "update/expr", desc = "Updates field if value is less than current (update), or returns minimum value (aggregation).", example = "{ $min: { lowScore: 10 } }" },
  { name = "$max", ret = "update/expr", desc = "Updates field if value is greater than current (update), or returns maximum value (aggregation).", example = "{ $max: { highScore: 99 } }" },
  { name = "$rename", ret = "update", desc = "Renames a field.", example = '{ $rename: { oldName: "newName" } }' },
  { name = "$currentDate", ret = "update", desc = "Sets the value of a field to the current date (Date or Timestamp).", example = "{ $currentDate: { lastModified: true } }" },
  { name = "$push", ret = "update/expr", desc = "Appends a value to an array (update), or collects values into an array ($group accumulator).", example = '{ $push: { tags: "featured" } }' },
  { name = "$addToSet", ret = "update/expr", desc = "Adds unique values to an array (update), or collects unique values ($group accumulator).", example = '{ $addToSet: { tags: "vip" } }' },
  { name = "$pop", ret = "update", desc = "Removes the first (-1) or last (1) element of an array.", example = "{ $pop: { queue: -1 } }" },
  { name = "$pull", ret = "update", desc = "Removes all array elements that match a specified condition.", example = '{ $pull: { tags: "deprecated" } }' },
  { name = "$pullAll", ret = "update", desc = "Removes all matching values from an array.", example = '{ $pullAll: { tags: ["a", "b"] } }' },
  { name = "$each", ret = "update", desc = "Modifies $push and $addToSet to append multiple items.", example = '{ $push: { tags: { $each: ["x", "y"] } } }' },
  { name = "$position", ret = "update", desc = "Specifies the insertion index in an array when using $push with $each.", example = '{ $push: { items: { $each: ["first"], $position: 0 } } }' },
  { name = "$bit", ret = "update", desc = "Performs bitwise AND, OR, or XOR updates of integer values.", example = "{ $bit: { flags: { or: 4 } } }" },

  -- Aggregation accumulators & expressions
  { name = "$sum", ret = "expr", desc = "Calculates and returns the sum of numeric values.", example = '{ total: { $sum: "$amount" } }' },
  { name = "$avg", ret = "expr", desc = "Returns the average value of numeric values.", example = '{ avgScore: { $avg: "$score" } }' },
  { name = "$first", ret = "expr", desc = "Returns the value from the first document in a group or first element of an array.", example = '{ firstOrder: { $first: "$createdAt" } }' },
  { name = "$last", ret = "expr", desc = "Returns the value from the last document in a group or last element of an array.", example = '{ lastOrder: { $last: "$createdAt" } }' },
  { name = "$cond", ret = "expr", desc = "Evaluates a boolean expression and returns one of two specified values.", example = '{ $cond: { if: { $gte: ["$qty", 10] }, then: "bulk", else: "single" } }' },
  { name = "$ifNull", ret = "expr", desc = "Returns the first non-null expression, or the fallback value.", example = '{ $ifNull: ["$nickname", "$name", "Anonymous"] }' },
  { name = "$switch", ret = "expr", desc = "Evaluates a series of case expressions and returns the first match.", example = '{ $switch: { branches: [{ case: { $gt: ["$x", 0] }, then: "pos" }], default: "non-pos" } }' },
  { name = "$concat", ret = "expr", desc = "Concatenates strings and returns the concatenated string.", example = '{ $concat: ["$firstName", " ", "$lastName"] }' },
  { name = "$concatArrays", ret = "expr", desc = "Concatenates arrays to return a single combined array.", example = '{ $concatArrays: ["$a", "$b"] }' },
  { name = "$filter", ret = "expr", desc = "Selects a subset of an array to return based on a condition.", example = '{ $filter: { input: "$items", as: "it", cond: { $gt: ["$$it.qty", 0] } } }' },
  { name = "$map", ret = "expr", desc = "Applies an expression to each item in an array and returns the mapped array.", example = '{ $map: { input: "$items", as: "it", in: "$$it.price" } }' },
  { name = "$reduce", ret = "expr", desc = "Applies an expression to each element in an array and combines them into a single value.", example = '{ $reduce: { input: "$nums", initialValue: 0, in: { $add: ["$$value", "$$this"] } } }' },
  { name = "$arrayElemAt", ret = "expr", desc = "Returns the element at the specified array index (supports negative indexes).", example = '{ $arrayElemAt: ["$items", 0] }' },
  { name = "$indexOfArray", ret = "expr", desc = "Searches an array for a value and returns the first matching index or -1.", example = '{ $indexOfArray: ["$tags", "vip"] }' },
  { name = "$mergeObjects", ret = "expr", desc = "Combines multiple documents into a single document.", example = '{ $mergeObjects: ["$defaults", "$overrides"] }' },
  { name = "$objectToArray", ret = "expr", desc = "Converts a document into an array of { k, v } documents.", example = '{ $objectToArray: "$meta" }' },
  { name = "$arrayToObject", ret = "expr", desc = "Converts an array of { k, v } pairs into a single document.", example = '{ $arrayToObject: "$pairs" }' },
  { name = "$toString", ret = "expr", desc = "Converts a value to a string.", example = '{ $toString: "$_id" }' },
  { name = "$toInt", ret = "expr", desc = "Converts a value to a 32-bit integer.", example = '{ $toInt: "$countStr" }' },
  { name = "$toLong", ret = "expr", desc = "Converts a value to a 64-bit integer.", example = '{ $toLong: "$idStr" }' },
  { name = "$toDouble", ret = "expr", desc = "Converts a value to a double.", example = '{ $toDouble: "$priceStr" }' },
  { name = "$toDecimal", ret = "expr", desc = "Converts a value to a Decimal128.", example = '{ $toDecimal: "$amount" }' },
  { name = "$toObjectId", ret = "expr", desc = "Converts a hex string to an ObjectId.", example = '{ $toObjectId: "$userIdStr" }' },
  { name = "$toDate", ret = "expr", desc = "Converts a value to a Date.", example = '{ $toDate: "$ts" }' },
  { name = "$toBool", ret = "expr", desc = "Converts a value to a boolean.", example = '{ $toBool: "$flag" }' },
  { name = "$dateToString", ret = "expr", desc = "Formats a Date object as a string.", example = '{ $dateToString: { format: "%Y-%m-%d", date: "$createdAt" } }' },
  { name = "$dateFromString", ret = "expr", desc = "Converts a date/time string to a Date object.", example = '{ $dateFromString: { dateString: "$dateStr" } }' },
  { name = "$dateDiff", ret = "expr", desc = "Returns the difference between two dates in the specified unit.", example = '{ $dateDiff: { startDate: "$start", endDate: "$end", unit: "day" } }' },
  { name = "$dateAdd", ret = "expr", desc = "Increments a Date object by a specified number of time units.", example = '{ $dateAdd: { startDate: "$createdAt", unit: "day", amount: 7 } }' },
  { name = "$dateTrunc", ret = "expr", desc = "Truncates a Date object to the specified unit.", example = '{ $dateTrunc: { date: "$createdAt", unit: "day" } }' },
  { name = "$regexMatch", ret = "expr", desc = "Performs a regex match in aggregation and returns a boolean.", example = '{ $regexMatch: { input: "$email", regex: /@acme\\.com$/i } }' },
  { name = "$regexFind", ret = "expr", desc = "Returns detailed match information for the first regex match in a string.", example = '{ $regexFind: { input: "$text", regex: /\\d+/ } }' },
  { name = "$split", ret = "expr", desc = "Divides a string into an array of substrings based on a delimiter.", example = '{ $split: ["$email", "@"] }' },
  { name = "$trim", ret = "expr", desc = "Removes whitespace (or specified characters) from both ends of a string.", example = '{ $trim: { input: "$name" } }' },
  { name = "$toLower", ret = "expr", desc = "Converts a string to lowercase.", example = '{ $toLower: "$email" }' },
  { name = "$toUpper", ret = "expr", desc = "Converts a string to uppercase.", example = '{ $toUpper: "$code" }' },
  { name = "$substrBytes", ret = "expr", desc = "Returns a substring starting at a byte index for a specified byte length.", example = '{ $substrBytes: ["$code", 0, 4] }' },
  { name = "$isArray", ret = "expr", desc = "Determines if the operand is an array.", example = '{ $isArray: "$tags" }' },
  { name = "$literal", ret = "expr", desc = "Returns a value without parsing (useful for literal strings starting with $).", example = '{ $literal: "$100" }' },
  { name = "$let", ret = "expr", desc = "Binds variables for use in a specified expression.", example = '{ $let: { vars: { total: { $add: ["$a", "$b"] } }, in: { $multiply: ["$$total", 2] } } }' },
  { name = "$add", ret = "expr", desc = "Adds numbers together or adds numbers and a date.", example = '{ $add: ["$price", "$tax"] }' },
  { name = "$subtract", ret = "expr", desc = "Subtracts two numbers or two dates.", example = '{ $subtract: ["$total", "$discount"] }' },
  { name = "$multiply", ret = "expr", desc = "Multiplies numbers together.", example = '{ $multiply: ["$price", "$qty"] }' },
  { name = "$divide", ret = "expr", desc = "Divides one number by another.", example = '{ $divide: ["$total", "$count"] }' },
  { name = "$round", ret = "expr", desc = "Rounds a number to a whole integer or specified decimal place.", example = '{ $round: ["$price", 2] }' },
  { name = "$abs", ret = "expr", desc = "Returns the absolute value of a number.", example = '{ $abs: "$delta" }' },
  { name = "$ceil", ret = "expr", desc = "Returns the smallest integer greater than or equal to the specified number.", example = '{ $ceil: "$val" }' },
  { name = "$floor", ret = "expr", desc = "Returns the largest integer less than or equal to the specified number.", example = '{ $floor: "$val" }' },

  -- System variables
  { name = "$$ROOT", ret = "var", desc = "References the root document currently being processed in the aggregation pipeline.", example = '{ $group: { _id: "$userId", doc: { $first: "$$ROOT" } } }' },
  { name = "$$CURRENT", ret = "var", desc = "References the start of the field path being processed in the aggregation pipeline.", example = '{ $set: { copy: "$$CURRENT" } }' },
  { name = "$$REMOVE", ret = "var", desc = "Conditionally excludes a field in $project / $set / $addFields.", example = '{ $set: { secret: { $cond: ["$isAdmin", "$secret", "$$REMOVE"] } } }' },
  { name = "$$NOW", ret = "var", desc = "Returns the current datetime value (constant across the whole operation).", example = '{ $set: { updatedAt: "$$NOW" } }' },
  { name = "$$DESCEND", ret = "var", desc = "Allowed return value for $redact: retain fields at current level and inspect embedded docs.", example = '{ $redact: { $cond: [cond, "$$DESCEND", "$$PRUNE"] } }' },
  { name = "$$PRUNE", ret = "var", desc = "Allowed return value for $redact: exclude all fields at current document/embedded level.", example = '{ $redact: { $cond: [cond, "$$DESCEND", "$$PRUNE"] } }' },
  { name = "$$KEEP", ret = "var", desc = "Allowed return value for $redact: retain all fields at current and embedded levels.", example = '{ $redact: { $cond: [cond, "$$KEEP", "$$PRUNE"] } }' },
}

local CATALOG = {
  db = { owner = "db", kind = Kind.Method, entries = DB_METHODS },
  collection = { owner = "Collection", kind = Kind.Method, entries = COLLECTION_METHODS },
  cursor = { owner = "Cursor", kind = Kind.Method, entries = CURSOR_METHODS },
  mongo = { owner = "Mongo", kind = Kind.Method, entries = MONGO_METHODS },
  rs = { owner = "rs", kind = Kind.Method, entries = RS_METHODS },
  sh = { owner = "sh", kind = Kind.Method, entries = SH_METHODS },
  ejson = { owner = "EJSON", kind = Kind.Method, entries = EJSON_METHODS },
  global = { owner = nil, kind = Kind.Function, entries = GLOBALS },
  operator = { owner = nil, kind = Kind.Operator, entries = OPERATORS },
}

local CURSOR_CREATORS = {
  find = true,
  aggregate = true,
  watch = true,
}

local CURSOR_CHAINERS = {
  sort = true,
  limit = true,
  skip = true,
  project = true,
  hint = true,
  batchSize = true,
  maxTimeMS = true,
  collation = true,
  comment = true,
  allowDiskUse = true,
  readPref = true,
  readConcern = true,
  pretty = true,
  noCursorTimeout = true,
  max = true,
  min = true,
  returnKey = true,
  showRecordId = true,
  tailable = true,
}

local function strip_line_comment(line)
  local quote = nil
  local i = 1
  local n = #line
  while i <= n do
    local ch = line:sub(i, i)
    if quote then
      if ch == "\\" then
        i = i + 1
      elseif ch == quote then
        quote = nil
      end
    else
      if ch == '"' or ch == "'" or ch == "`" then
        quote = ch
      elseif ch == "/" and line:sub(i + 1, i + 1) == "/" then
        return line:sub(1, i - 1)
      end
    end
    i = i + 1
  end
  return line
end

local function find_matching_open(str, close_idx, open_ch, close_ch)
  local depth = 0
  local quote = nil
  for i = close_idx, 1, -1 do
    local ch = str:sub(i, i)
    if quote then
      if ch == quote then
        local bs = 0
        local j = i - 1
        while j >= 1 and str:sub(j, j) == "\\" do
          bs = bs + 1
          j = j - 1
        end
        if bs % 2 == 0 then
          quote = nil
        end
      end
    else
      if ch == '"' or ch == "'" or ch == "`" then
        quote = ch
      elseif ch == close_ch then
        depth = depth + 1
      elseif ch == open_ch then
        depth = depth - 1
        if depth == 0 then
          return i
        end
      end
    end
  end
  return nil
end

local function gather_prefix(bufnr, row, current_prefix)
  local start_row = math.max(1, row - 25)
  local parts = {}
  if start_row < row then
    local prev_lines = vim.api.nvim_buf_get_lines(bufnr, start_row - 1, row - 1, false)
    for _, l in ipairs(prev_lines) do
      table.insert(parts, strip_line_comment(l))
    end
  end
  table.insert(parts, current_prefix)
  return table.concat(parts, "\n")
end

local classify_receiver

local function lookup_var_type(bufnr, row, ident, depth)
  if row <= 1 then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row - 1, false)
  for i = #lines, 1, -1 do
    local cleaned = strip_line_comment(lines[i])
    local rhs = cleaned:match("^%s*const%s+" .. ident .. "%s*=%s*(.+)")
      or cleaned:match("^%s*let%s+" .. ident .. "%s*=%s*(.+)")
      or cleaned:match("^%s*var%s+" .. ident .. "%s*=%s*(.+)")
      or cleaned:match("^%s*" .. ident .. "%s*=%s*(.+)")
    if rhs then
      rhs = vim.trim(rhs):gsub(";%s*$", "")
      return classify_receiver(rhs, bufnr, i, depth + 1)
    end
  end
  return nil
end

function M.detect_buffer_db(bufnr, row)
  bufnr = bufnr or 0
  if not row then
    if bufnr == 0 or bufnr == vim.api.nvim_get_current_buf() then
      row = vim.api.nvim_win_get_cursor(0)[1]
    else
      row = vim.api.nvim_buf_line_count(bufnr)
    end
  end
  if row < 1 then
    return nil
  end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row, false)
  for i = #lines, 1, -1 do
    local cleaned = strip_line_comment(lines[i])
    local name = cleaned:match('^%s*use%s*%(%s*["\']([^"\']+)["\']%s*%)')
      or cleaned:match("^%s*use%s+([%w_%-]+)%s*;?%s*$")
      or cleaned:match('^%s*db%s*=%s*db%.getSiblingDB%s*%(%s*["\']([^"\']+)["\']%s*%)')
    if name then
      return name
    end
  end
  return nil
end

classify_receiver = function(text, bufnr, row, depth)
  depth = depth or 0
  if depth > 8 then
    return nil
  end
  text = vim.trim(text)
  if text == "" then
    return nil
  end

  -- 1. Method or function call: ...foo(...)
  if text:sub(-1) == ")" then
    local open_idx = find_matching_open(text, #text, "(", ")")
    if not open_idx then
      return nil
    end
    local before_paren = vim.trim(text:sub(1, open_idx - 1))
    local ns, ne = before_paren:find("[%w_]+$")
    if not ns then
      return nil
    end
    local name = before_paren:sub(ns, ne)
    local pre_name = vim.trim(before_paren:sub(1, ns - 1))
    local call_base = pre_name:sub(-1) == "." and pre_name:sub(1, -2) or nil

    if name == "getSiblingDB" or name == "getDB" then
      local arg = text:sub(open_idx + 1, #text - 1):match('^%s*["\']([^"\']+)["\']%s*$')
      return "db", arg
    elseif name == "connect" then
      return "db", false
    elseif name == "getCollection" then
      return "collection"
    elseif name == "getMongo" or name == "Mongo" then
      return "mongo"
    elseif name == "explain" then
      if call_base and classify_receiver(call_base, bufnr, row, depth + 1) == "collection" then
        return "collection"
      end
      return nil
    elseif CURSOR_CREATORS[name] then
      return "cursor"
    elseif CURSOR_CHAINERS[name] then
      if call_base and classify_receiver(call_base, bufnr, row, depth + 1) == "cursor" then
        return "cursor"
      end
      return nil
    end
    return nil
  end

  -- 2. Bracket access on db: db["my-collection"]
  if text:sub(-1) == "]" then
    local open_idx = find_matching_open(text, #text, "[", "]")
    if open_idx then
      local base = text:sub(1, open_idx - 1)
      if classify_receiver(base, bufnr, row, depth + 1) == "db" then
        return "collection"
      end
    end
    return nil
  end

  -- 3. Property access on db: db.users, db.getSiblingDB("x").users
  local dot_s = text:find("%.%s*[%w_]+$")
  if dot_s then
    local base = text:sub(1, dot_s - 1)
    if classify_receiver(base, bufnr, row, depth + 1) == "db" then
      return "collection"
    end
    return nil
  end

  -- 4. Standalone identifier: db, rs, sh, EJSON, or local variable
  local s, e = text:find("[%w_]+$")
  if not s then
    return nil
  end
  local prev = s > 1 and text:sub(s - 1, s - 1) or ""
  if prev == "." then
    return nil
  end
  local ident = text:sub(s, e)
  if ident == "db" then
    return "db", M.detect_buffer_db(bufnr, row)
  elseif ident == "rs" then
    return "rs"
  elseif ident == "sh" then
    return "sh"
  elseif ident == "EJSON" then
    return "ejson"
  end
  if bufnr and row then
    return lookup_var_type(bufnr, row, ident, depth)
  end
  return nil
end

local function collection_doc_md(col, db_name, env)
  local expr = mongo.collection_expr(col.name)
  local kind_label = "Collection"
  if col.type == "view" then
    kind_label = "View"
  elseif col.type == "timeseries" then
    kind_label = "Timeseries collection"
  end
  local where = (db_name and db_name ~= "") and ("database `" .. db_name .. "`") or "current database"
  if env then
    where = where .. " (`" .. env .. "`)"
  end
  return table.concat({
    "`" .. expr .. "`",
    "",
    kind_label .. " in " .. where .. ".",
    "",
    "```js",
    expr .. ".find().limit(10)",
    "```",
  }, "\n")
end

local function build_collection_items(entry, env, row0, start_col, end_col, mode)
  local items = {}
  local db_name = entry.db ~= "" and entry.db or nil
  for _, col in ipairs(entry.collections or {}) do
    local is_ident = mongo.is_valid_js_ident(col.name)
    local new_text
    if mode == "dot" then
      new_text = is_ident and col.name or ("getCollection(" .. vim.json.encode(col.name) .. ")")
    else
      new_text = col.name
    end

    local is_system = col.name:sub(1, 7) == "system."
    local type_label = col.type or "collection"
    local desc = db_name and (type_label .. " (" .. db_name .. ")") or type_label
    local detail = type_label .. " in " .. (db_name or "db") .. (env and (" (" .. env .. ")") or "")

    table.insert(items, {
      label = col.name,
      labelDetails = {
        description = desc,
      },
      filterText = col.name,
      sortText = (is_system and "1_" or "0_") .. col.name,
      kind = Kind.Struct,
      detail = detail,
      documentation = {
        kind = "markdown",
        value = collection_doc_md(col, db_name, env),
      },
      insertTextFormat = Format.PlainText,
      textEdit = {
        newText = new_text,
        range = {
          start = { line = row0, character = start_col },
          ["end"] = { line = row0, character = end_col },
        },
      },
    })
  end
  return items
end

local function build_items(group_key, row0, start_col, end_col, has_open_paren)
  local group = CATALOG[group_key]
  if not group then
    return {}
  end
  local items = {}
  for _, entry in ipairs(group.entries) do
    local new_text = entry.name
    local fmt = Format.PlainText
    if entry.args and not has_open_paren then
      if entry.no_args then
        new_text = entry.name .. "()"
      else
        new_text = entry.name .. "($1)"
        fmt = Format.Snippet
      end
    end

    local detail = entry.name .. (entry.args or "")
    if entry.ret then
      detail = detail .. " -> " .. entry.ret
    end

    local label_details = nil
    if entry.args or entry.ret then
      label_details = {
        detail = entry.args,
        description = entry.ret,
      }
    end

    table.insert(items, {
      label = entry.name,
      labelDetails = label_details,
      sortText = group_key == "db" and ("2_" .. entry.name) or nil,
      kind = entry.kind or group.kind,
      detail = detail,
      documentation = {
        kind = "markdown",
        value = doc_md(entry, group.owner),
      },
      insertTextFormat = fmt,
      textEdit = {
        newText = new_text,
        range = {
          start = { line = row0, character = start_col },
          ["end"] = { line = row0, character = end_col },
        },
      },
    })
  end
  return items
end

local function find_open_string(str)
  local quote = nil
  local q_idx = nil
  local i = 1
  local n = #str
  while i <= n do
    local ch = str:sub(i, i)
    if quote then
      if ch == "\\" then
        i = i + 1
      elseif ch == quote then
        quote = nil
        q_idx = nil
      end
    else
      if ch == '"' or ch == "'" or ch == "`" then
        quote = ch
        q_idx = i
      elseif ch == "/" and str:sub(i + 1, i + 1) == "/" then
        return nil, nil
      end
    end
    i = i + 1
  end
  return quote, q_idx
end

local function find_string_at(line, idx)
  local quote = nil
  local q_open = nil
  local i = 1
  local n = #line
  while i <= n do
    local ch = line:sub(i, i)
    if quote then
      if ch == "\\" then
        i = i + 1
      elseif ch == quote then
        if idx >= q_open and idx <= i then
          return q_open, i, line:sub(q_open + 1, i - 1)
        end
        quote = nil
        q_open = nil
      end
    else
      if ch == '"' or ch == "'" then
        quote = ch
        q_open = i
      elseif ch == "/" and line:sub(i + 1, i + 1) == "/" then
        break
      end
    end
    i = i + 1
  end
  return nil, nil, nil
end

local function detect_string_collection_context(bufnr, row, before_quote)
  -- 1. db.getCollection("...") or db.getSiblingDB("x").getCollection("...")
  local gc_base = before_quote:match("^(.-)%.%s*getCollection%s*%(%s*$")
  if gc_base then
    local prefix = gather_prefix(bufnr, row, gc_base)
    local receiver, db_name = classify_receiver(prefix, bufnr, row)
    if receiver == "db" and db_name ~= false then
      return true, db_name
    end
  end

  -- 2. db["..."] or db.getSiblingDB("x")["..."]
  local br_base = before_quote:match("^(.-)%[%s*$")
  if br_base then
    local prefix = gather_prefix(bufnr, row, br_base)
    local receiver, db_name = classify_receiver(prefix, bufnr, row)
    if receiver == "db" and db_name ~= false then
      return true, db_name
    end
  end

  -- 3. db.createView("viewName", "sourceCollection", ...)
  local cv_base = before_quote:match('^(.-)%.%s*createView%s*%(%s*["\'][^"\']*["\']%s*,%s*$')
  if cv_base then
    local prefix = gather_prefix(bufnr, row, cv_base)
    local receiver, db_name = classify_receiver(prefix, bufnr, row)
    if receiver == "db" and db_name ~= false then
      return true, db_name
    end
  end

  -- 4. Aggregation stage collection keys: from ($lookup/$graphLookup), coll ($unionWith), into ($merge), $out
  local key = before_quote:match("([%w_%$]+)%s*:%s*$")
    or before_quote:match('["\']([%w_%$]+)["\']%s*:%s*$')
  if key == "from" or key == "coll" or key == "into" or key == "$out" then
    return true, M.detect_buffer_db(bufnr, row)
  end

  return false, nil
end

local function complete_with_collections(bufnr, db_name, row0, start_col, end_col, mode, base_items, callback)
  local path, env = mongo.get_selected_env(bufnr)
  if not path or not env then
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = base_items,
    })
    return
  end

  local cached, is_fresh = mongo.get_cached_collections(bufnr, db_name)
  if cached and cached.collections then
    local items = vim.list_extend(
      build_collection_items(cached, env, row0, start_col, end_col, mode),
      base_items
    )
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = items,
    })
    if not is_fresh then
      mongo.fetch_collections({
        bufnr = bufnr,
        path = path,
        env = env,
        db_name = db_name,
        silent = true,
      })
    end
    return
  end

  local done = false
  local timer = nil
  local cancel_fetch = nil

  local function cleanup()
    if timer then
      if not timer:is_closing() then
        timer:stop()
        timer:close()
      end
      timer = nil
    end
    if cancel_fetch then
      cancel_fetch()
      cancel_fetch = nil
    end
  end

  local function finish(entry)
    if done then
      return
    end
    done = true
    cleanup()
    local items = base_items
    if entry and entry.collections then
      items = vim.list_extend(
        build_collection_items(entry, env, row0, start_col, end_col, mode),
        base_items
      )
    end
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = items,
    })
  end

  if #base_items > 0 then
    timer = uv.new_timer()
    timer:start(
      mongo.config.completion_fallback_timeout_ms or 2500,
      0,
      vim.schedule_wrap(function()
        finish(nil)
      end)
    )
  end

  cancel_fetch = mongo.fetch_collections({
    bufnr = bufnr,
    path = path,
    env = env,
    db_name = db_name,
    silent = true,
  }, function(entry)
    finish(entry)
  end)

  return function()
    if not done then
      done = true
      cleanup()
    end
  end
end

-- blink.cmp source interface
function M.new(opts)
  local self = setmetatable({}, { __index = M })
  self.opts = opts or {}
  return self
end

function M:enabled()
  return mongo.is_mongo_buf(0)
end

function M:get_trigger_characters()
  return { ".", "$", '"', "'" }
end

function M:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or 0
  local row = ctx.cursor[1]
  local col = ctx.cursor[2]
  local line = ctx.line or vim.api.nvim_get_current_line()
  local before = line:sub(1, col)
  local after = line:sub(col + 1)
  local has_open_paren = after:match("^%s*%(") ~= nil
  local row0 = row - 1

  -- 1. MongoDB $ / $$ operators
  local op_prefix = before:match("(%$+%w*)$")
  if op_prefix then
    local start_col = col - #op_prefix
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = build_items("operator", row0, start_col, col, false),
    })
    return
  end

  -- 2. Collection names inside string literals (getCollection("..."), db["..."], $lookup from: "...", etc.)
  local quote, q_idx = find_open_string(before)
  if quote then
    if quote == '"' or quote == "'" then
      local is_coll_ctx, db_name = detect_string_collection_context(bufnr, row, before:sub(1, q_idx - 1))
      if is_coll_ctx then
        return complete_with_collections(bufnr, db_name, row0, q_idx, col, "string", {}, callback)
      end
    end
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = {},
    })
    return
  end

  -- 3. Member access after '.'
  local dot_s, _, word = before:find("%.([%w_]*)$")
  if dot_s then
    local start_col = col - #word
    local prefix = gather_prefix(bufnr, row, before:sub(1, dot_s - 1))
    local receiver, db_name = classify_receiver(prefix, bufnr, row)
    local items = receiver and build_items(receiver, row0, start_col, col, has_open_paren) or {}
    if receiver == "db" and db_name ~= false then
      return complete_with_collections(bufnr, db_name, row0, start_col, col, "dot", items, callback)
    end
    callback({
      is_incomplete_forward = true,
      is_incomplete_backward = true,
      items = items,
    })
    return
  end

  -- 4. Top-level globals & BSON constructors
  local word_prefix = before:match("([%w_]+)$") or ""
  local start_col = col - #word_prefix
  callback({
    is_incomplete_forward = true,
    is_incomplete_backward = true,
    items = build_items("global", row0, start_col, col, has_open_paren),
  })
end

local function find_entry(group_key, name)
  local group = CATALOG[group_key]
  if not group then
    return nil, nil
  end
  for _, entry in ipairs(group.entries) do
    if entry.name == name then
      return entry, group.owner
    end
  end
  return nil, nil
end

local function find_collection(bufnr, db_name, name)
  local cached, _, env = mongo.get_cached_collections(bufnr, db_name)
  if not (cached and cached.collections) then
    return nil, nil, env
  end
  for _, col in ipairs(cached.collections) do
    if col.name == name then
      return col, cached.db, env
    end
  end
  return nil, cached.db, env
end

local function db_hover_footer(bufnr, row)
  local path, env = mongo.get_selected_env(bufnr)
  if not path or not env then
    return { "", "_No environment selected (run `:MongoEnv` or `<leader>me`)._" }
  end
  local db_name = M.detect_buffer_db(bufnr, row)
  local cached, is_fresh = mongo.get_cached_collections(bufnr, db_name)
  if not is_fresh then
    mongo.fetch_collections({ bufnr = bufnr, path = path, env = env, db_name = db_name, silent = true })
  end
  if not (cached and cached.collections) then
    return {
      "",
      "**Environment:** `" .. env .. "`" .. (db_name and (" (database `" .. db_name .. "`)") or ""),
      "_Loading collections... (or run `:MongoCollections` / `<leader>mc`)_",
    }
  end
  local db_label = cached.db ~= "" and cached.db or (db_name or "default")
  local lines = {
    "",
    string.format("**Environment:** `%s` · **Database:** `%s`", env, db_label),
  }
  local cols = cached.collections
  if #cols == 0 then
    table.insert(lines, "**Collections:** _(none)_")
  else
    local limit = math.min(#cols, 30)
    local names = {}
    for i = 1, limit do
      table.insert(names, "`" .. cols[i].name .. "`")
    end
    local suffix = #cols > limit and (", … and " .. (#cols - limit) .. " more") or ""
    table.insert(lines, string.format("**Collections (%d):** %s%s", #cols, table.concat(names, ", "), suffix))
  end
  return lines
end

-- Hover documentation for the MongoDB function/operator/collection under the cursor.
function M.hover()
  local bufnr = 0
  local pos = vim.api.nvim_win_get_cursor(0)
  local row, col = pos[1], pos[2]
  local line = vim.api.nvim_get_current_line()
  local idx = col + 1

  -- Check if cursor is inside a string literal representing a collection name
  local q_open, _, str_val = find_string_at(line, idx)
  if q_open and str_val and str_val ~= "" then
    local is_coll_ctx, db_name = detect_string_collection_context(bufnr, row, line:sub(1, q_open - 1))
    if is_coll_ctx then
      local col_entry, resolved_db, env = find_collection(bufnr, db_name, str_val)
      if col_entry then
        local md = vim.split(collection_doc_md(col_entry, resolved_db, env), "\n")
        vim.lsp.util.open_floating_preview(md, "markdown", { border = "rounded", focus_id = "mongo_hover" })
        return
      end
    end
  end

  if not line:sub(idx, idx):match("[%w_%$]") then
    if #vim.lsp.get_clients({ bufnr = bufnr }) > 0 then
      vim.lsp.buf.hover()
    end
    return
  end

  -- Expand around cursor over word chars and '$'
  local s = idx
  while s > 1 and line:sub(s - 1, s - 1):match("[%w_%$]") do
    s = s - 1
  end
  local e = idx
  while e <= #line and line:sub(e, e):match("[%w_%$]") do
    e = e + 1
  end
  local token = line:sub(s, e - 1)

  local entry, owner
  if token ~= "" then
    if token:sub(1, 1) == "$" then
      entry, owner = find_entry("operator", token)
    else
      local before_token = line:sub(1, s - 1)
      if before_token:match("%.%s*$") then
        local dot_pos = before_token:find("%.%s*$")
        local prefix = gather_prefix(bufnr, row, before_token:sub(1, dot_pos - 1))
        local receiver, db_name = classify_receiver(prefix, bufnr, row)
        if receiver then
          entry, owner = find_entry(receiver, token)
          if not entry and receiver == "db" and db_name ~= false then
            local col_entry, resolved_db, env = find_collection(bufnr, db_name, token)
            if col_entry then
              local md = vim.split(collection_doc_md(col_entry, resolved_db, env), "\n")
              vim.lsp.util.open_floating_preview(md, "markdown", { border = "rounded", focus_id = "mongo_hover" })
              return
            end
          end
        end
      else
        entry, owner = find_entry("global", token)
      end
      if not entry then
        for _, key in ipairs({ "collection", "cursor", "db", "global", "mongo", "rs", "sh", "ejson" }) do
          entry, owner = find_entry(key, token)
          if entry then
            break
          end
        end
      end
    end
  end

  if entry then
    local md = vim.split(doc_md(entry, owner), "\n")
    if not owner and entry.name == "db" then
      vim.list_extend(md, db_hover_footer(bufnr, row))
    end
    vim.lsp.util.open_floating_preview(md, "markdown", { border = "rounded", focus_id = "mongo_hover" })
    return
  end

  if #vim.lsp.get_clients({ bufnr = bufnr }) > 0 then
    vim.lsp.buf.hover()
  elseif token ~= "" then
    vim.notify("Mongo: no docs for " .. token, vim.log.levels.INFO)
  end
end

return M
