fn main() {
    println!("cargo:rerun-if-changed=LICENSE");
    println!("cargo:rerun-if-changed=windows/launcher.rc");
    println!("cargo:rerun-if-changed=windows/launcher.manifest");
    embed_resource::compile("windows/launcher.rc", embed_resource::NONE)
        .manifest_required()
        .expect("Windows resource compiler required");
}
