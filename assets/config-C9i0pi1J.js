var e={accentColor:`#4fc3f7`,basePath:`/`,baseUrl:`https://purr.nixcafe.org`,codeHighlight:{langAlias:{sol:`solidity`,bash:`shellscript`,sh:`shellscript`,shell:`shellscript`,zsh:`shellscript`,md:`markdown`,js:`javascript`,cjs:`javascript`,mjs:`javascript`,rs:`rust`,ts:`typescript`,cts:`typescript`,mts:`typescript`,mmd:`mermaid`},themes:{light:`github-light`,dark:`github-dark-dimmed`}},colorScheme:`dark`,description:`Nix flake framework based on directory layout, namespaces, and modules`,editLink:{text:`Suggest changes to this page`,link:`https://github.com/nixcafe/nixcafe-docs/edit/main/apps/purr-docs/src/pages/:path`},feedback:!1,head:`_vocs-fn_() => ({
		meta: {
			ogType: "website",
			ogSiteName: "nixcafe",
			twitterCard: "summary_large_image",
			robots: "index, follow",
			author: "nixcafe",
			themeColor: "#0d0d0d"
		},
		link: [{
			rel: "sitemap",
			type: "application/xml",
			href: "https://purr.nixcafe.org/sitemap.xml"
		}],
		script: [{
			type: "application/ld+json",
			textContent: {
				"@context": "https://schema.org",
				"@graph": [{
					"@type": "SoftwareSourceCode",
					name: "purr",
					description: "Nix flake framework based on directory layout, namespaces, and modules",
					url: "https://purr.nixcafe.org",
					codeRepository: "https://github.com/nixcafe/purr",
					programmingLanguage: "Nix",
					applicationCategory: "DeveloperApplication",
					license: "CC0-1.0"
				}, {
					"@type": "WebSite",
					name: "purr",
					url: "https://purr.nixcafe.org",
					description: "purr documentation"
				}]
			}
		}]
	})`,iconUrl:{light:`/logo.svg`,dark:`/logo-dark.svg`},jsonLd:!0,logoUrl:{light:`/logo.svg`,dark:`/logo-dark.svg`},renderStrategy:`full-static`,search:{query:{boostDocument:`_vocs-fn_(_id, _term, storedFields) => {
                    const priority = storedFields?.['searchPriority'] ?? 1;
                    const href = storedFields?.['href'];
                    const isDocsPath = href?.startsWith('/docs/');
                    // Treat /docs/ as root for depth calculation (subtract 1)
                    const segments = href ? href.split('/').filter(Boolean).length : 1;
                    const depth = isDocsPath ? Math.max(segments - 1, 1) : segments;
                    const depthBoost = 1 / Math.max(depth, 1);
                    const docsBoost = isDocsPath ? 1.5 : 1;
                    return priority * depthBoost * docsBoost;
                }`,combineWith:`AND`,fuzzy:.2,prefix:!0,boost:{title:4,subtitle:3,text:2,category:1,titles:1}},boostDocument:`_vocs-fn_(_id, _term, storedFields) => {
                    const priority = storedFields?.['searchPriority'] ?? 1;
                    const href = storedFields?.['href'];
                    const isDocsPath = href?.startsWith('/docs/');
                    // Treat /docs/ as root for depth calculation (subtract 1)
                    const segments = href ? href.split('/').filter(Boolean).length : 1;
                    const depth = isDocsPath ? Math.max(segments - 1, 1) : segments;
                    const depthBoost = 1 / Math.max(depth, 1);
                    const docsBoost = isDocsPath ? 1.5 : 1;
                    return priority * depthBoost * docsBoost;
                }`,combineWith:`AND`,fuzzy:.2,prefix:!0,boost:{title:4,subtitle:3,text:2,category:1,titles:1}},sidebar:[{text:`Introduction`,link:`/`},{text:`Guide`,collapsed:!1,items:[{text:`flake-parts Integration`,link:`/flake-parts`},{text:`mkFlake Usage`,link:`/mkflake`},{text:`Module System`,link:`/modules`},{text:`Directory Structure`,link:`/directory-structure`},{text:`Systems & Homes`,link:`/systems-homes`},{text:`Host Meta`,link:`/meta`},{text:`hydraJobs`,link:`/hydrajobs`}]},{text:`Reference`,collapsed:!1,items:[{text:`API Reference`,link:`/api`}]}],socials:[{icon:`github`,link:`https://github.com/nixcafe`}],title:`purr`,titleTemplate:`%s – purr`};export{e as t};