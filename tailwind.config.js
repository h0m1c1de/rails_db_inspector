// Used by bin/build_css. Class names must appear whole in these files to be found.
module.exports = {
  content: ["./app/views/**/*.erb", "./app/helpers/**/*.rb"],
  theme: {
    extend: {
      fontFamily: {
        mono: ["ui-monospace", "SFMono-Regular", "Menlo", "Monaco", "Consolas", "monospace"],
      },
    },
  },
};
