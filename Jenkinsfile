// busyyaks CI: every pushed branch runs scripts/ci/test.sh once per stage of the list scripts/ci/stages prints (the gates
// in parallel, then the install machines; the same list the Actions workflow's matrix reads — what each stage checks is
// in test.sh's header) — and reports ONE GitHub commit status, context `jenkins/ci`, whose link is this build.
// A PR shows its head branch's status. The forge (GitHub or Gitea) is the checkout's origin host (scripts/ci/forge). The test stages run on the public runner's CPU quota (docker --cpus, scripts/ci/runner.env).
//
// Daily: the default branch's job (the one branch job: the filter builds only it and PRs) also builds once a
// day, so an advisory published since the last push is found by that build, not by the next feature PR. A red DAILY
// build opens (or comments on) the issue "Daily CI red on <branch>" on this repo (scripts/ci/forge alert): GitHub
// notifies the repo's watchers — the maintainer — of it.
//
// Jenkins side: a multibranch job reading this file from SCM (this repository's own branches and pull requests; a
// fork's pull request is GitHub Actions', never here), an agent with a Docker CLI on a daemon it may start containers
// on — chosen by the controller's global env BUSYYAKS_CI_AGENT_LABEL (unset → the build fails: an agent, never the
// controller, runs the builds) — and Secret Text credentials, each used only for its own forge:
//   `github-pat`  the origin is on github.com: FORGE_TOKEN for every forge call (status, default branch, branch head,
//                 base fetch, daily alert; a token allowed to post statuses and open issues on this repo)
//   `gitea-token` the origin is on any other host (Gitea): FORGE_TOKEN for the same calls (a Gitea token that may read
//                 the repo, post statuses and open issues). The GitHub token is never sent to Gitea.
//   `github-read` on EVERY forge: CI_GITHUB_READ_TOKEN of the audit stage only, which always reads api.github.com — a
//                 read-only token of its own (public data; no write scope), so the audit stage, which runs the change's
//                 code, never holds a token that can post statuses or open issues
// The forge is decided once, in Checkout, by scripts/ci/forge kind (the rule the script itself uses). A credential the
// controller does not hold fails the build naming its id; no other credential stands in for it.
// The repo the status goes to is read from the checkout's origin remote — nothing about the deployment is written here.
//
// README badges (coverage · branches · tests): after the gates pass on the repository's DEFAULT branch (asked from
// GitHub, never a card/PR branch), scripts/ci/badges reads the Ruby + vitest summaries from this build's logs and
// PATCHes shields.io endpoint JSON into the public gist BADGE_GIST_ID (the one the README's badge URLs read) with the
// Secret Text credential BADGE_CREDENTIAL (a token that may write gists and nothing else: a fine-grained PAT with the
// account permission Gists = read/write, stored in THIS job's folder credential store — the other jobs on the
// controller cannot name it). A fork points these two at its own gist and credential. An update that fails fails the
// build, and the status then says the gates passed.
//
// Tokens never appear on a command line: this file runs no curl; scripts/ci/forge and scripts/ci/badges call GitHub
// through scripts/ci/lib/forge-api.sh, which feeds the Authorization header through a pipe (argv shows /dev/fd/N) —
// /proc/*/cmdline (ps) is readable by every uid. The token still sits in the step's env
// (/proc/*/environ: same uid only), which the other executor's build shares: the job, not the branch, is the boundary.
// Credential variables are only ever referenced from single-quoted shell, never Groovy-interpolated (that would write
// them into the build's flow-node XML).

pipeline {
  // `env` here is the controller's global env (Jenkinsfile code cannot set it before this point). A label that is unset,
  // or that the controller's job restrictions do not let this job run on, never builds: it fails or waits in the queue.
  agent { label requiredAgentLabel() }

  // Builds of one branch run side by side (card #573: a push to `local` no longer queues behind the build before it,
  // each lands on any free trusted agent). What two overlapping builds share is made safe where
  // it is shared: each posts the status of its OWN commit; the README badges are published only by the build of the
  // branch's current head (an older build that finishes last never writes over a newer one's numbers).
  options {
    timestamps()
    timeout(time: 60, unit: 'MINUTES')   // the gates + the install machines (card #573)
    buildDiscarder(logRotator(numToKeepStr: '30'))
  }

  // No `triggers { githubPush() }`: the multibranch job's branch source already builds on the repo webhook's push
  // event, and a githubPush() trigger on the branch job built the same push a second time.
  // The daily build: branch jobs only (no CHANGE_ID) — the job's filter leaves the default branch as the one branch job.
  // A PR job gets cron('') = a TimerTrigger with an empty spec, which never fires.
  triggers { cron(env.CHANGE_ID ? '' : 'H 5 * * *') }

  environment {
    BADGE_GIST_ID = 'f4d62c00382e99d2952e6185510eeb75'
    BADGE_CREDENTIAL = 'badge-gist-token'
  }

  stages {
    stage('Checkout') {
      steps {
        script {
          // A fork's pull request is GitHub Actions' (disposable runners), never this Jenkins: its code would run on
          // this host. Jenkins builds the default branch and pull requests from this repository's own branches. Were
          // fork PR discovery ever switched on, an untrusted fork PR runs the default branch's copy of this file, so
          // this refusal holds there.
          if (env.CHANGE_FORK) {
            error("pull request ${env.CHANGE_ID} from fork ${env.CHANGE_FORK} refused: forks are built by GitHub Actions only")
          }
        }
        checkout scm
        script {
          env.GIT_SHA = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
          // the forge (GitHub or Gitea) and the repo are read from the checkout's origin (scripts/ci/forge); an origin
          // that names neither fails the build
          env.FORGE_REPO = sh(returnStdout: true, script: 'scripts/ci/forge repo').trim()
          env.FORGE_CREDENTIAL = forgeCredential(sh(returnStdout: true, script: 'scripts/ci/forge kind').trim())
          env.DEFAULT_BRANCH = defaultBranch()
          // the flake gate's base (scripts/ci/test.sh flake): a PR's target branch, fetched (a PR build checks out the
          // PR head only); a branch build's previous commit
          if (env.CHANGE_ID) {
            withForgeToken {
              sh 'scripts/ci/forge fetch-base "$CHANGE_TARGET"'
            }
            env.CI_BASE_REF = "refs/remotes/origin/${env.CHANGE_TARGET}"
          } else {
            env.CI_BASE_REF = 'HEAD~1'
          }
          echo "Building ${env.FORGE_REPO}@${env.GIT_SHA} (${env.BRANCH_NAME}; default branch ${env.DEFAULT_BRANCH})"
          sh 'rm -rf "$WORKSPACE_TMP/ci-logs" "$WORKSPACE_TMP/badges"'
        }
        notifyForge('pending', 'Gates running, then the install machines')
      }
    }

    // The gates run in parallel, one branch per name in scripts/ci/stages (the list the Actions workflow's matrix and
    // test.sh read too — no stage is named in this file but the one that needs a credential)
    stage('Gates') {
      steps { script { parallel(stageBranches('gates')) } }
      post { success { script { env.GATES_PASSED = 'true' } } }
    }

    // Install FOR REAL (card #573): each its own disposable machine (scripts/ci/machine-run: systemd, a user
    // manager and a Docker daemon of its own, in a privileged container of this agent's ROOTLESS daemon). The README
    // Quickstart → the stack → the systemd --user installers → doctor → the desktop entry. After the gates, so a red
    // gate costs no machine; two machines at a time per build (each peaks ~4 GB of memory and ~2.6 GB of disk); across builds the agent's
    // executors bound them: at most 2 × its executors machines run on one agent at once. Screenshots
    // and a failure's logs are archived with the build (ci-artifacts/).
    // no credential is bound here: a machine runs the change's own code as its root
    // the machine image is built once (scripts/ci/stages prepare), then every install stage (scripts/ci/stages install) runs
    stage('Machine image') { steps { script { gate(stageWords('prepare')[0]) } } }
    stage('Install') {
      environment { CI_ARTIFACTS = "${env.WORKSPACE}/ci-artifacts" }
      steps { script { parallel(stageBranches('install')) } }
      post { success { script { env.MACHINES_PASSED = 'true' } } }
    }

    stage('Badges') {
      when { expression { env.BRANCH_NAME == env.DEFAULT_BRANCH && !env.CHANGE_ID } }
      steps {
        script {
          // read once, a few seconds before the publish: a newer head's build is ≥ 20 min behind this point, so it
          // publishes after this one whenever the head moves in between
          String head = branchHead(env.BRANCH_NAME)
          env.BADGES_FROM_HEAD = (head == env.GIT_SHA) ? 'true' : 'false'
          if (env.BADGES_FROM_HEAD != 'true') { echo "Badges NOT published by this build: ${env.BRANCH_NAME} is at ${head} now, this build is ${env.GIT_SHA}: the head's build publishes them" }
        }
        withCredentials([string(credentialsId: env.BADGE_CREDENTIAL, variable: 'GIST_TOKEN')]) {
          sh '''#!/usr/bin/env bash
            set -euo pipefail
            [ "$BADGES_FROM_HEAD" = true ] || exit 0
            scripts/ci/badges render "$WORKSPACE_TMP/badges" "$WORKSPACE_TMP/ci-logs/ruby.log" "$WORKSPACE_TMP/ci-logs/frontend.log"
            scripts/ci/badges publish "$BADGE_GIST_ID" "$WORKSPACE_TMP/badges"
          '''
        }
      }
    }
  }

  post {
    always   { archiveArtifacts artifacts: 'ci-artifacts/**', allowEmptyArchive: true }
    success  { notifyForge('success', 'Gates + install passed') }
    failure  {
      notifyForge('failure', env.MACHINES_PASSED ? 'Gates + install passed; README badge update failed — see the build log' : env.GATES_PASSED ? 'Gates passed; machine image / install failed — see the build log' : 'CI failed — see the build log')
      script { if (dailyBuild()) { alertForge("Daily CI red on ${env.BRANCH_NAME}", 'The daily build of this branch failed; the build log says which stage and why.') } }
    }
    unstable { notifyForge('failure', 'CI unstable') }
    aborted  { notifyForge('error', 'Build aborted') }
    cleanup  { cleanWs() }
  }
}

// The agent label the controller sets for this job (global env BUSYYAKS_CI_AGENT_LABEL). No default: an unset label
// would let `agent any` land the build on the controller itself.
String requiredAgentLabel() {
  String label = env.BUSYYAKS_CI_AGENT_LABEL
  if (!label?.trim()) {
    error('BUSYYAKS_CI_AGENT_LABEL is not set on this Jenkins (Manage Jenkins → System → Global properties) — the label of the agents that run this job')
  }
  return label.trim()
}

// The names scripts/ci/stages prints for a list (`gates`, `install`) or `prepare`, space-separated → a list.
List<String> stageWords(String list) {
  String words = list == 'prepare' ? 'prepare' : "words ${list}"
  return sh(returnStdout: true, script: "scripts/ci/stages ${words}").trim().tokenize(' ')
}

// One parallel branch per stage of the list. The libgit2 audit reads GitHub authenticated: the read-only
// credential github-read as CI_GITHUB_READ_TOKEN, never github-pat. No other stage gets a credential.
Map<String, Closure> stageBranches(String list) {
  Map<String, Closure> branches = [:]
  for (String name in stageWords(list)) {
    String stageName = name
    branches[stageName] = {
      if (stageName == 'audit') {
        withCredentials([string(credentialsId: 'github-read', variable: 'CI_GITHUB_READ_TOKEN')]) { gate(stageName) }
      } else {
        gate(stageName)
      }
    }
  }
  return branches
}

// The Jenkins credential id holding the token of the origin's forge (scripts/ci/forge kind): never the other forge's.
String forgeCredential(String kind) {
  switch (kind) {
    case 'github': return 'github-pat'
    case 'gitea': return 'gitea-token'
    default: error("scripts/ci/forge kind answered '${kind}': no credential is known for that forge")
  }
}

// FORGE_TOKEN = the credential of the origin's forge, for the block only.
void withForgeToken(Closure body) {
  withCredentials([string(credentialsId: env.FORGE_CREDENTIAL, variable: 'FORGE_TOKEN')]) { body() }
}

// One gate, its output also kept in $WORKSPACE_TMP/ci-logs/<suite>.log (outside the checkout) for the badges.
void gate(String suite) {
  sh """#!/usr/bin/env bash
    set -euo pipefail
    export CI_GITHUB_CACHE_DIR="\$HOME/.cache/busyyaks-ci/github-etags"   # the agent user's, kept across builds
    mkdir -p "\$WORKSPACE_TMP/ci-logs"
    scripts/ci/test.sh ${suite} 2>&1 | tee "\$WORKSPACE_TMP/ci-logs/${suite}.log"
  """
}


// A build the cron trigger started (the daily build), not a push or a PR
boolean dailyBuild() {
  return !currentBuild.getBuildCauses('hudson.triggers.TimerTrigger$TimerTriggerCause').isEmpty()
}

// scripts/ci/forge alert: the open issue with this title gets a comment, or a new issue is opened. Title and text reach
// the script as env, so nothing Groovy-interpolates into the shell.
void alertForge(String title, String text) {
  withForgeToken {
    withEnv(["ALERT_TITLE=${title}", "ALERT_TEXT=${text}", "FORGE_BUILD_URL=${env.BUILD_URL}"]) {
      sh 'scripts/ci/forge alert "$ALERT_TITLE" "$ALERT_TEXT"'
    }
  }
}

// The sha a branch points at now (scripts/ci/forge branch-head). Unreadable fails the build.
String branchHead(String branch) {
  withForgeToken {
    withEnv(["HEAD_BRANCH=${branch}"]) {
      return sh(returnStdout: true, script: 'scripts/ci/forge branch-head "$HEAD_BRANCH"').trim()
    }
  }
}

// The forge's default branch for this repo (scripts/ci/forge default-branch). Unreadable fails the build.
String defaultBranch() {
  withForgeToken {
    return sh(returnStdout: true, script: 'scripts/ci/forge default-branch').trim()
  }
}

// The jenkins/ci commit status (scripts/ci/forge status). A status that cannot be posted FAILS the build: a green
// build GitHub never heard about would look exactly like a PR with no CI. State and text reach the script as env, so
// nothing Groovy-interpolates into the shell.
void notifyForge(String state, String description) {
  if (!env.GIT_SHA || !env.FORGE_REPO) { error("no commit/repo known yet — cannot post the commit status ${state}") }
  withForgeToken {
    withEnv(["FORGE_STATE=${state}", "FORGE_DESCRIPTION=${description}", "FORGE_SHA=${env.GIT_SHA}", "FORGE_BUILD_URL=${env.BUILD_URL}"]) {
      sh 'scripts/ci/forge status "$FORGE_STATE" "$FORGE_DESCRIPTION"'
    }
  }
}
