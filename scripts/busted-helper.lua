local fennel = require("fennel")
fennel.path = "./hosts/fennel/src/?.fnl;./?.fnl;" .. fennel.path
fennel["macro-path"] = "./hosts/fennel/src/?.fnl;" .. fennel["macro-path"]
fennel.install()
