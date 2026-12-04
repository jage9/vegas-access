-- Story-only illustrations that appear without a text box.
function readStoryCutscene(v)
  -- In the wedding scene, the church doorway stays visible at both sides
  -- while dialogue can cover the center.
  if v.tile(0,6)==0x0c and v.tile(1,6)==0x0d and v.tile(2,6)==0x0e and
     v.tile(29,6)==0x09 and v.tile(30,6)==0x0a and v.tile(31,6)==0x0b and
     v.tile(9,0)==0x49 and v.tile(22,0)==0x4a then
    return {id="story-wedding",
      overview="Wedding. A bride and groom stand in a church doorway above a flight of stairs"}
  end
end
